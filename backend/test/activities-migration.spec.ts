// eslint-disable-next-line @typescript-eslint/no-var-requires
const { Client } = require('pg');
type Client = any;
import { spawnSync } from 'node:child_process';
import { join } from 'node:path';
import { prepareActivities, finishActivities } from '../src/common/activities-migration';

/**
 * The migration check: a shop with real data on the OLD schema is upgraded, and every id, invoice number,
 * balance and stock movement must come out exactly as it went in. Not "should": this test compares them.
 */
const base = process.env.DATABASE_URL!;
const url = base.replace(/\/[^/?]+(\?|$)/, '/almarwa_migration_check$1');
const admin = base.replace(/\/[^/?]+(\?|$)/, '/postgres$1');

const digest = async (c: Client) => {
  const q = async (sql: string) => (await c.query(sql)).rows;
  return {
    sale: await q('SELECT id, number, "totalPiasters", "cashPiasters", status FROM "Sale" ORDER BY id'),
    line: await q('SELECT id, "saleId", "itemId", qty, "unitPricePiasters" FROM "SaleLine" ORDER BY id'),
    item: await q('SELECT id, name, stock, "pricePiasters", "costPiasters" FROM "Item" ORDER BY id'),
    move: await q('SELECT id, "itemId", type, qty FROM "StockMove" ORDER BY id'),
    party: await q('SELECT id, name, kind FROM "Party" ORDER BY id'),
    entry: await q('SELECT id, "partyId", kind, "amountPiasters" FROM "PartyEntry" ORDER BY id'),
    users: await q('SELECT id, username FROM "User" ORDER BY id'),
    // balance of the customer: what the account says before and after
    balance: await q(`SELECT "partyId", SUM("amountPiasters")::int AS total FROM "PartyEntry" GROUP BY "partyId" ORDER BY "partyId"`),
  };
};

describe('activities migration is meaning-preserving', () => {
  jest.setTimeout(180_000);
  let c: Client;
  const before: any = {};
  beforeAll(async () => {
    const a = new Client({ connectionString: admin }); await a.connect();
    await a.query('DROP DATABASE IF EXISTS almarwa_migration_check WITH (FORCE)');
    await a.query('CREATE DATABASE almarwa_migration_check'); await a.end();
    const r = spawnSync(process.execPath, [require.resolve('prisma/build/index.js'), 'db', 'push', '--skip-generate', '--schema', join(__dirname, 'fixtures', 'schema-before-activities.prisma')],
      { env: { ...process.env, DATABASE_URL: url }, encoding: 'utf8' });
    if (r.status !== 0) throw new Error(`old schema did not load: ${r.stdout}${r.stderr}`);
    c = new Client({ connectionString: url }); await c.connect();
    await c.query(`INSERT INTO "User" (username,"passwordHash","fullName",role) VALUES ('u1','x','أحمد','OWNER')`);
    await c.query(`INSERT INTO "Shift" ("userId","floatPiasters") SELECT id, 50000 FROM "User"`);
    await c.query(`INSERT INTO "Category" (name) VALUES ('بقالة')`);
    await c.query(`INSERT INTO "Item" (name,"categoryId","pricePiasters","costPiasters",stock) SELECT 'شاي', c.id, 8500, 6000, 61 FROM "Category" c`);
    await c.query(`INSERT INTO "Party" (name,kind) VALUES ('عميل','CUSTOMER')`);
    await c.query(`INSERT INTO "Sale" (number,"shiftId","userId","subtotalPiasters","totalPiasters","cashPiasters") SELECT 12345678, s.id, s."userId", 8500, 8500, 8500 FROM "Shift" s`);
    await c.query(`INSERT INTO "SaleLine" ("saleId","itemId",qty,"unitPricePiasters","unitCostPiasters") SELECT sa.id, i.id, 1, 8500, 6000 FROM "Sale" sa, "Item" i`);
    await c.query(`INSERT INTO "StockMove" ("itemId",type,qty,"userId") SELECT i.id,'SALE',-1,u.id FROM "Item" i, "User" u`);
    await c.query(`INSERT INTO "PartyEntry" ("partyId",at,kind,"amountPiasters","userId") SELECT p.id, now(), 'PAYMENT', 3000, u.id FROM "Party" p, "User" u`);
    await c.query(`INSERT INTO "Counter" (name,value) VALUES ('sale',12345678)`);
    Object.assign(before, await digest(c));
  });
  afterAll(async () => { await c?.end(); });

  it('same ids, same invoice numbers, same balances, same movements, and the next invoice continues after the last', async () => {
    const env = { ...process.env, DATABASE_URL: url };
    await prepareActivities(url);
    // the plain push, exactly as the Setup runs it: no data-loss flag, so Prisma must find every key already there
    const push = spawnSync(process.execPath, [require.resolve('prisma/build/index.js'), 'db', 'push', '--skip-generate'],
      { env, cwd: process.cwd(), encoding: 'utf8' });
    if (push.status !== 0) throw new Error(`plain schema push refused: ${push.stdout}${push.stderr}`);
    await finishActivities(url);
    const after = await digest(c);
    expect(after).toEqual(before);
    // every old row now belongs to activity 1, and nothing else exists
    for (const t of ['Sale', 'SaleLine', 'Item', 'StockMove', 'Party', 'PartyEntry', 'Category', 'Shift']) {
      const r = await c.query(`SELECT DISTINCT "activityId" FROM "${t}"`);
      expect(r.rows).toEqual([{ activityId: 1 }]);
    }
    // the receipt counter carried over: the next invoice is 12345679, not 1
    const k = await c.query(`SELECT name, value FROM "Counter"`);
    expect(k.rows).toEqual([{ name: 'sale:1', value: 12345678 }]);
    // and the database itself refuses a write with no activity, or a link across activities
    await expect(c.query(`INSERT INTO "Category"(name) VALUES ('x')`)).rejects.toThrow(/activityId/);
    await c.query(`INSERT INTO "Activity"(name) VALUES ('نشاط تاني')`);
    await c.query(`INSERT INTO "Category"(name,"activityId") VALUES ('c2', 2)`);
    await expect(c.query(`INSERT INTO "Item"(name,"pricePiasters","activityId","categoryId") VALUES ('i',1,1,(SELECT id FROM "Category" WHERE "activityId"=2))`)).rejects.toThrow(/foreign key/);
  });
});
