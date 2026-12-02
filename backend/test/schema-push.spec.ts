// eslint-disable-next-line @typescript-eslint/no-var-requires
const { Client } = require('pg');
import { applySchema, isSafeSchemaSql } from '../src/schema-push';

/** The Setup's first start must never wait for a keyboard answer (b30 hung on a prisma y/N prompt). */
describe('schema push', () => {
  const base = process.env.DATABASE_URL!.replace(/\/[^/]*$/, '');
  const mkdb = async (name: string) => {
    const c = new Client({ connectionString: `${base}/postgres` }); await c.connect();
    await c.query(`DROP DATABASE IF EXISTS ${name}`); await c.query(`CREATE DATABASE ${name}`); await c.end();
    return `${base}/${name}`;
  };
  const sql = async (url: string, q: string) => { const c = new Client({ connectionString: url }); await c.connect(); try { return (await c.query(q)).rows; } finally { await c.end(); } };
  const env = (url: string) => ({ ...process.env, DATABASE_URL: url });

  it('classifies SQL: additive is safe, drops and required columns are not', () => {
    expect(isSafeSchemaSql('CREATE UNIQUE INDEX "x" ON "User"("a");\nALTER TABLE "User" ADD COLUMN "j" TEXT;').safe).toBe(true);
    expect(isSafeSchemaSql('ALTER TABLE "User" DROP COLUMN "x";').safe).toBe(false);
    // the temporary activity default is dropped in the same ALTER TABLE as new columns (an upgrade from an older version)
    expect(isSafeSchemaSql('ALTER TABLE "Sale" ADD COLUMN "voidReason" TEXT,\nALTER COLUMN "activityId" DROP DEFAULT;').safe).toBe(true);
    expect(isSafeSchemaSql('ALTER TABLE "Sale" ADD COLUMN "n" INTEGER NOT NULL,\nALTER COLUMN "activityId" DROP DEFAULT;').safe).toBe(false);
    expect(isSafeSchemaSql('ALTER TABLE "Sale" DROP COLUMN "x",\nALTER COLUMN "activityId" DROP DEFAULT;').safe).toBe(false);
    expect(isSafeSchemaSql('ALTER TABLE "User" ADD COLUMN "j" TEXT NOT NULL;').safe).toBe(false);
    expect(isSafeSchemaSql('ALTER TABLE "User" ADD COLUMN "j" TEXT NOT NULL DEFAULT \'a\';').safe).toBe(true);
    expect(isSafeSchemaSql('DROP TABLE "Item";').safe).toBe(false);
  });

  it('old database missing the unique index: applied without any question, data kept', async () => {
    const url = await mkdb('push_old');
    applySchema(env(url));
    await sql(url, `INSERT INTO "User"(username,"passwordHash","fullName") VALUES ('a','h','A')`);
    await sql(url, 'DROP INDEX "User_badgeHash_key"');
    applySchema(env(url)); // would hang on the y/N prompt before the fix
    expect((await sql(url, `SELECT count(*)::int AS n FROM pg_indexes WHERE indexname = 'User_badgeHash_key'`))[0].n).toBe(1);
    expect((await sql(url, 'SELECT count(*)::int AS n FROM "User"'))[0].n).toBe(1);
  }, 120_000);

  it('a change that would delete data is refused with a readable message', async () => {
    const url = await mkdb('push_destructive');
    applySchema(env(url));
    await sql(url, `ALTER TABLE "User" ADD COLUMN legacy TEXT`);
    await sql(url, `INSERT INTO "User"(username,"passwordHash","fullName",legacy) VALUES ('a','h','A','keep me')`);
    expect(() => applySchema(env(url))).toThrow(/ممكن يمسح بيانات|فشل تجهيز/);
    expect((await sql(url, 'SELECT legacy FROM "User"'))[0].legacy).toBe('keep me');
  }, 120_000);
});
