import { execFileSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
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
}

/**
 * Single-install mode: when DATABASE_URL is not set, run a private PostgreSQL
 * (npm "embedded-postgres") inside the data folder and apply the schema.
 * Called once, from the primary process only.
 */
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
    const pg = new EmbeddedPostgres({ databaseDir: pgDir, user: 'almarwa', password, port, persistent: true });
    const fresh = !existsSync(join(pgDir, 'PG_VERSION'));
    const step = async (what: string, f: () => Promise<unknown>) => {
      try { await f(); } catch (e: any) {
        const detail = e instanceof Error ? e.message : (e === undefined || e === null ? '' : typeof e === 'string' ? e : JSON.stringify(e));
        throw new Error(`فشل ${what} لقاعدة البيانات: ${detail || 'بدون تفاصيل'}. لو الرسالة بتقول إن التشغيل بصلاحيات Administrator مش مسموح، شغّل البرنامج من حساب ويندوز عادي. وشوف إن فيه مساحة فاضية على القرص.`);
      }
    };
    if (fresh) await step('تجهيز', () => pg.initialise());
    await step('تشغيل', () => pg.start());
    if (fresh) await pg.createDatabase('almarwa');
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
  // apply schema (never accepts data loss: a destructive change fails loudly instead)
  execFileSync(process.execPath, [require.resolve('prisma/build/index.js'), 'db', 'push', '--skip-generate'],
    { env: process.env, stdio: 'inherit' });
}
