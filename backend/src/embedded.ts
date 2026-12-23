import { randomBytes } from 'node:crypto';
import { existsSync, mkdirSync, rmSync, readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { resolvePort } from './common/ports';
import { applySchema } from './schema-push';
import { finishActivities, prepareActivities } from './common/activities-migration';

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
 * A private PostgreSQL that is already running on this data folder, read from postmaster.pid
 * (line 1 = pid, line 4 = port). Used after an upgrade: the previous install's database can still be running,
 * and a second one on the same folder always fails, which leaves the app with no server.
 */
export function runningPostmaster(pgDir: string): { pid: number; port: number } | null {
  try {
    const f = join(pgDir, 'postmaster.pid');
    if (!existsSync(f)) return null;
    const lines = readFileSync(f, 'utf8').split(/\r?\n/);
    const pid = Number(lines[0]);
    const port = Number(lines[3]);
    if (!Number.isInteger(pid) || pid <= 0 || !Number.isInteger(port) || port < 1024 || port > 65535) return null;
    try { process.kill(pid, 0); } catch { return null; } // pid file left behind by a database that is not running
    return { pid, port };
  } catch { return null; }
}

/**
 * Single-install mode: when DATABASE_URL is not set, run a private PostgreSQL
 * (npm "embedded-postgres") inside the data folder and apply the schema.
 * Called once, from the primary process only.
 */
const stamp = (m: string) => console.log(`[${new Date().toISOString()}] ${m}`);


/**
 * The database password.
 *
 * A new install gets its own random one, kept in the data folder with owner-only rights: every
 * copy of the program used to share `almarwa-local`, so any process (or any forward of the
 * database port) could open the shop's data with a password printed in the source. An install
 * made before this change keeps the password its data was created with, so an upgrade never
 * locks the shop out of its own database.
 */
export function pgPassword(dataDir: string, fresh: boolean, env: NodeJS.ProcessEnv = process.env): string {
  if (env.ALMARWA_PG_PASSWORD) return env.ALMARWA_PG_PASSWORD;
  const file = join(dataDir, 'pg.password');
  if (existsSync(file)) {
    const kept = readFileSync(file, 'utf8').trim();
    if (kept) return kept;
  }
  const value = fresh ? randomBytes(24).toString('hex') : 'almarwa-local';
  try {
    mkdirSync(dataDir, { recursive: true });
    writeFileSync(file, value, { mode: 0o600 });
  } catch { /* read-only data folder: the password still works for this run */ }
  return value;
}

export async function ensureDatabase(): Promise<void> {
  if (!process.env.DATABASE_URL) {
    const dataDir = process.env.ALMARWA_DATA ?? join(homedir(), '.almarwa');
    const pgDir = join(dataDir, 'pgdata');
    mkdirSync(dataDir, { recursive: true });
    // temp files (e.g. the one-time pg password file) live in our own data folder, so a locked-down system TEMP cannot stop startup
    const tmp = join(dataDir, 'tmp');
    mkdirSync(tmp, { recursive: true });
    process.env.TEMP = tmp; process.env.TMP = tmp; process.env.TMPDIR = tmp;
    const fresh = !existsSync(join(pgDir, 'PG_VERSION'));
    const password = pgPassword(dataDir, fresh);
    // An upgrade can leave the previous install's database running (its files were in use, or it runs under another
    // Windows account). Start on top of it: a second PostgreSQL on the same folder always fails, and then the app has
    // no server at all. Only a database that answers with our own user and password is reused.
    const running = fresh ? null : runningPostmaster(pgDir);
    const reuse = running && (await dbEncoding(running.port, password)) ? running.port : null;
    // own private port range (never 5432, which a shared PostgreSQL such as KAYAN's may use); a busy port is skipped
    const port = reuse ?? await resolvePort({ name: 'قاعدة البيانات', envName: 'ALMARWA_PG_PORT', env: process.env.ALMARWA_PG_PORT, start: 55432, count: 20 });
    // embedded-postgres is ESM-only; a real dynamic import survives the CommonJS build
    tolerateRefusedChmodOnWindows();
    const esmImport = new Function('m', 'return import(m)') as (m: string) => Promise<any>;
    const { default: EmbeddedPostgres } = await esmImport('embedded-postgres');
    // UTF8 always: the Windows locale may pick WIN1252/1256, which cannot store every Arabic letter. Locale C = plain, predictable ordering.
    const make = () => new EmbeddedPostgres({ databaseDir: pgDir, user: 'almarwa', password, port, persistent: true, initdbFlags: ['--encoding=UTF8', '--locale=C'] });
    let pg = make();
    const step = async (what: string, f: () => Promise<unknown>) => {
      try { await f(); } catch (e: any) {
        const detail = e instanceof Error ? e.message : (e === undefined || e === null ? '' : typeof e === 'string' ? e : JSON.stringify(e));
        throw new Error(`فشل ${what} لقاعدة البيانات: ${detail || 'بدون تفاصيل'}. لو الرسالة بتقول إن التشغيل بصلاحيات Administrator مش مسموح، شغّل البرنامج من حساب ويندوز عادي. وشوف إن فيه مساحة فاضية على القرص.`);
      }
    };
    if (reuse) stamp('قاعدة البيانات شغالة من نسخة سابقة على نفس المجلد، هنكمل عليها من غير ما نشغّل واحدة تانية.');
    else {
      stamp(fresh ? 'تجهيز قاعدة بيانات جديدة (أول مرة، ممكن ياخد دقيقة أو أكتر)...' : 'تشغيل قاعدة البيانات...');
      if (fresh) await step('تجهيز', () => pg.initialise());
      await step('تشغيل', () => pg.start());
    }
    if (fresh) await pg.createDatabase('almarwa');
    else if (!reuse) {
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
      }
    }
    stamp('قاعدة البيانات شغالة.');
    process.env.DATABASE_URL = `postgresql://almarwa:${password}@localhost:${port}/almarwa`;
    process.env.ALMARWA_DATA = dataDir;
    if (!reuse) {
      // only a database we started is ours to stop; one left by the previous install keeps running for the next start
      const stop = async () => { try { await pg.stop(); } finally { process.exit(0); } };
      process.on('SIGINT', stop);
      process.on('SIGTERM', stop);
    }
  }
  // per-install random signing secret, kept in the data folder (never a shared default)
  if (!process.env.JWT_SECRET) {
    const dir = process.env.ALMARWA_DATA ?? join(homedir(), '.almarwa');
    mkdirSync(dir, { recursive: true });
    const f = join(dir, 'jwt.secret');
    if (!existsSync(f)) writeFileSync(f, randomBytes(48).toString('hex'), { mode: 0o600 });
    process.env.JWT_SECRET = readFileSync(f, 'utf8').trim();
  }
  // apply schema (never accepts data loss: a destructive change fails loudly instead)
  stamp('تجهيز جداول البرنامج...');
  // activities: the column that carries the activity is filled for the rows already there, and its
  // temporary default is removed right after the schema is pushed (see activities-migration.ts)
  await prepareActivities(process.env.DATABASE_URL!);
  applySchema(process.env);
  await finishActivities(process.env.DATABASE_URL!);
  stamp('الجداول جاهزة.');
}
