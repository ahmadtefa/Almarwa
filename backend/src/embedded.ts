import { execFileSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { resolvePort } from './common/ports';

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
    // own private port range (never 5432, which a shared PostgreSQL such as KAYAN's may use); a busy port is skipped
    const port = await resolvePort({ name: 'قاعدة البيانات', envName: 'ALMARWA_PG_PORT', env: process.env.ALMARWA_PG_PORT, start: 55432, count: 20 });
    const password = process.env.ALMARWA_PG_PASSWORD ?? 'almarwa-local';
    // embedded-postgres is ESM-only; a real dynamic import survives the CommonJS build
    const esmImport = new Function('m', 'return import(m)') as (m: string) => Promise<any>;
    const { default: EmbeddedPostgres } = await esmImport('embedded-postgres');
    const pg = new EmbeddedPostgres({ databaseDir: pgDir, user: 'almarwa', password, port, persistent: true });
    const fresh = !existsSync(join(pgDir, 'PG_VERSION'));
    if (fresh) await pg.initialise();
    await pg.start();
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
