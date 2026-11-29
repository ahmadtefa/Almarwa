import { execFileSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { existsSync, mkdirSync, rmSync, readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { resolvePort } from './common/ports';

/**
 * The PostgreSQL library tries to chmod postgres.exe at start. On Windows that is meaningless (no exec bit),
 * and a normal user cannot do it under Program Files. Ignore a refused chmod there so a normal user can start the server.
 */
function tolerateRefusedChmodOnWindows(): void {
  if (process.platform !== 'win32') return;
  // eslint-disable-next-line @typescript-eslint/no-var-requires
  const fsp = require('node:fs/promises');
  const orig = fsp.chmod.bind(fsp);
  fsp.chmod = async (...a: any[]) => { try { return await orig(...a); } catch (e: any) { if (e?.code === 'EPERM' || e?.code === 'EACCES') return; throw e; } };
  // also refresh named ESM bindings (import { chmod }); the library's default import sees the patched object either way
  require('node:module').syncBuiltinESMExports();
}

async function pgQuery(port: number, password: string, sql: string): Promise<any[] | null> {
  try {
    const esmImport = new Function('m', 'return import(m)') as (m: string) => Promise<any>;
    const pgm = await esmImport('pg');
    const Client = (pgm.default ?? pgm).Client;
    const c = new Client({ host: 'localhost', port, user: 'almarwa', password, database: 'postgres' });
    await c.connect();
    try { return (await c.query(sql)).rows; } finally { await c.end(); }
  } catch { return null; }
}
async function dbEncoding(port: number, password: string): Promise<string | null> {
  const r = await pgQuery(port, password, "SELECT pg_encoding_to_char(encoding) AS e FROM pg_database WHERE datname='almarwa'");
  return r?.[0]?.e ?? null;
}
async function dbHasData(port: number, password: string): Promise<boolean> {
  try {
    const esmImport = new Function('m', 'return import(m)') as (m: string) => Promise<any>;
    const pgm = await esmImport('pg');
    const c = new ((pgm.default ?? pgm).Client)({ host: 'localhost', port, user: 'almarwa', password, database: 'almarwa' });
    await c.connect();
    try { return Number((await c.query('SELECT count(*)::int AS n FROM "Item"')).rows[0].n) > 0 || Number((await c.query('SELECT count(*)::int AS n FROM "Sale"')).rows[0].n) > 0; } finally { await c.end(); }
  } catch { return false; } // no tables yet (first start never finished): nothing to lose
}

/**
 * Single-install mode: when DATABASE_URL is not set, run a private PostgreSQL
 * (npm "embedded-postgres") inside the data folder and apply the schema.
 * Called once, from the primary process only.
 */
const stamp = (m: string) => console.log(`[${new Date().toISOString()}] ${m}`);

export async function ensureDatabase(): Promise<void> {
  if (!process.env.DATABASE_URL) {
    const dataDir = process.env.ALMARWA_DATA ?? join(homedir(), '.almarwa');
    const pgDir = join(dataDir, 'pgdata');
    mkdirSync(dataDir, { recursive: true });
    // temp files (e.g. the one-time pg password file) live in our own data folder, so a locked-down system TEMP cannot stop startup
    const tmp = join(dataDir, 'tmp');
    mkdirSync(tmp, { recursive: true });
    process.env.TEMP = tmp; process.env.TMP = tmp; process.env.TMPDIR = tmp;
    // own private port range (never 5432, which a shared PostgreSQL such as KAYAN's may use); a busy port is skipped
    const port = await resolvePort({ name: 'قاعدة البيانات', envName: 'ALMARWA_PG_PORT', env: process.env.ALMARWA_PG_PORT, start: 55432, count: 20 });
    const password = process.env.ALMARWA_PG_PASSWORD ?? 'almarwa-local';
    // embedded-postgres is ESM-only; a real dynamic import survives the CommonJS build
    tolerateRefusedChmodOnWindows();
    const esmImport = new Function('m', 'return import(m)') as (m: string) => Promise<any>;
    const { default: EmbeddedPostgres } = await esmImport('embedded-postgres');
    // UTF8 always: the Windows locale may pick WIN1252/1256, which cannot store every Arabic letter. Locale C = plain, predictable ordering.
    const make = () => new EmbeddedPostgres({ databaseDir: pgDir, user: 'almarwa', password, port, persistent: true, initdbFlags: ['--encoding=UTF8', '--locale=C'] });
    let pg = make();
    let fresh = !existsSync(join(pgDir, 'PG_VERSION'));
    const step = async (what: string, f: () => Promise<unknown>) => {
      try { await f(); } catch (e: any) {
        const detail = e instanceof Error ? e.message : (e === undefined || e === null ? '' : typeof e === 'string' ? e : JSON.stringify(e));
        throw new Error(`فشل ${what} لقاعدة البيانات: ${detail || 'بدون تفاصيل'}. لو الرسالة بتقول إن التشغيل بصلاحيات Administrator مش مسموح، شغّل البرنامج من حساب ويندوز عادي. وشوف إن فيه مساحة فاضية على القرص.`);
      }
    };
    stamp(fresh ? 'تجهيز قاعدة بيانات جديدة (أول مرة، ممكن ياخد دقيقة أو أكتر)...' : 'تشغيل قاعدة البيانات...');
    if (fresh) await step('تجهيز', () => pg.initialise());
    await step('تشغيل', () => pg.start());
    if (fresh) await pg.createDatabase('almarwa');
    else {
      // a data folder made by an older start may use a non-UTF8 encoding: reset it if empty, otherwise explain clearly
      const enc = await dbEncoding(port, password);
      if (enc && enc !== 'UTF8') {
        if (await dbHasData(port, password)) {
          await pg.stop();
          throw new Error(`قاعدة البيانات الحالية بترميز ${enc} ومش بتدعم كل الحروف العربية. اعمل نسخة احتياطية من البرنامج القديم، وبعدين امسح مجلد ${pgDir} وشغّل البرنامج تاني واسترجع النسخة.`);
        }
        try { await pg.stop(); } catch { /* already stopped */ }
        await new Promise(r => setTimeout(r, 1500)); // let Windows release the files
        try { rmSync(pgDir, { recursive: true, force: true, maxRetries: 10, retryDelay: 500 }); }
        catch (e: any) {
          throw new Error(`مقدرناش نمسح مجلد قاعدة البيانات القديم (${pgDir}): ${e?.code ?? e?.message ?? 'سبب غير معروف'}. اقفل أي نسخة شغالة من المروه (Task Manager: almarwa-node.exe و postgres.exe) أو اعمل Restart للجهاز، وبعدين شغّل البرنامج تاني.`);
        }
        pg = make();
        await step('تجهيز', () => pg.initialise());
        await step('تشغيل', () => pg.start());
        await pg.createDatabase('almarwa');
        fresh = true;
      }
    }
    stamp('قاعدة البيانات شغالة.');
    process.env.DATABASE_URL = `postgresql://almarwa:${password}@localhost:${port}/almarwa`;
    process.env.ALMARWA_DATA = dataDir;
    const stop = async () => { try { await pg.stop(); } finally { process.exit(0); } };
    process.on('SIGINT', stop);
    process.on('SIGTERM', stop);
  }
  // per-install random signing secret, kept in the data folder (never a shared default)
  if (!process.env.JWT_SECRET) {
    const dir = process.env.ALMARWA_DATA ?? join(homedir(), '.almarwa');
    mkdirSync(dir, { recursive: true });
    const f = join(dir, 'jwt.secret');
    if (!existsSync(f)) writeFileSync(f, randomBytes(48).toString('hex'), { mode: 0o600 });
    process.env.JWT_SECRET = readFileSync(f, 'utf8').trim();
  }
  // Columns that older installs lack. Adding a UNIQUE column to a table that already has rows makes
  // `prisma db push` stop and ask a yes/no question; nobody can answer it here. These statements add them
  // first (nullable, so nothing is lost and no duplicates are possible). A fresh database has no tables yet
  // and simply skips them.
  await addKnownAdditiveColumns();
  // apply schema (never accepts data loss: a destructive change fails loudly instead).
  // stdin is closed on purpose: if Prisma ever needs an answer it stops with an error instead of waiting forever.
  stamp('تجهيز جداول البرنامج...');
  try {
    execFileSync(process.execPath, [require.resolve('prisma/build/index.js'), 'db', 'push', '--skip-generate'],
      { env: { ...process.env, CI: '1' }, stdio: ['ignore', 'inherit', 'inherit'], timeout: 300_000 });
  } catch (e: any) {
    throw new Error(`فشل تجهيز جداول البرنامج (${e?.code === 'ETIMEDOUT' ? 'أخد أكتر من 5 دقايق' : 'شوف السطور اللي فوق في السجل'}). جرّب تقفل برنامج الحماية مؤقتًا أو تضيف مجلد البرنامج وC:\\ProgramData\\AlmarwaLite للاستثناءات، وبعدين شغّل «Almarwa Server» تاني.`);
  }
  stamp('الجداول جاهزة.');
}

async function addKnownAdditiveColumns(): Promise<void> {
  const statements = [
    `ALTER TABLE "User" ADD COLUMN IF NOT EXISTS "badgeHash" TEXT`,
    `CREATE UNIQUE INDEX IF NOT EXISTS "User_badgeHash_key" ON "User"("badgeHash")`,
    `ALTER TABLE "Sale" ADD COLUMN IF NOT EXISTS "clientKey" TEXT`,
    `CREATE UNIQUE INDEX IF NOT EXISTS "Sale_clientKey_key" ON "Sale"("clientKey")`,
  ];
  let client: any;
  try {
    const esmImport = new Function('m', 'return import(m)') as (m: string) => Promise<any>;
    const pgm = await esmImport('pg');
    const Client = (pgm.default ?? pgm).Client;
    client = new Client({ connectionString: process.env.DATABASE_URL });
    await client.connect();
  } catch { return; }
  try {
    for (const sql of statements) {
      try { await client.query(sql); } catch { /* table not there yet (fresh database) or already done */ }
    }
  } finally { try { await client.end(); } catch { /* ignore */ } }
}
