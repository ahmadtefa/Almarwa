import { PrismaClient } from '@prisma/client';

/**
 * One shop, several activities (فرع / نشاط) in the same database.
 *
 * Every row of shop data carries activityId. The column started life with DEFAULT 1 only so this
 * migration could fill the rows that were already there; the default is dropped at the end, so a
 * write with no activity is refused by the database itself instead of landing in activity 1.
 *
 * Nothing here changes a value that was already stored: it adds a column, moves shop-wide unique
 * indexes and foreign keys to include the activity, and drops the temporary default. Ids, invoice
 * numbers, balances and stock movements stay exactly as they were.
 */

export const FIRST_ACTIVITY = 'النشاط الأساسي';

/** Tables that hold shop data. User and Setting stay shared: one login and one licence for the PC. */
export const SCOPED_TABLES = [
  'Category', 'Item', 'ItemImage', 'StockMove', 'Shift', 'Sale', 'LoyaltyEvent', 'LoyaltyReset', 'DrawerMove', 'ItemPriceLog',
  'SaleLine', 'SaleReturn', 'SaleReturnLine', 'StockAlert', 'StockBatch', 'Purchase', 'PurchaseLine',
  'PurchaseReturn', 'PurchaseReturnLine', 'ExpenseCategory', 'Expense', 'ItemUnit', 'Party', 'PartyEntry', 'AuditLog',
];

/** A shop-wide unique becomes unique inside one activity: two activities may both have invoice 1. */
const UNIQUE_SWAPS: Array<[table: string, oldName: string, newName: string, columns: string]> = [
  ['Category', 'Category_name_key', 'Category_activityId_name_key', '"activityId", name'],
  ['Item', 'Item_barcode_key', 'Item_activityId_barcode_key', '"activityId", barcode'],
  ['ItemUnit', 'ItemUnit_barcode_key', 'ItemUnit_activityId_barcode_key', '"activityId", barcode'],
  ['Sale', 'Sale_number_key', 'Sale_activityId_number_key', '"activityId", number'],
  ['Sale', 'Sale_clientKey_key', 'Sale_activityId_clientKey_key', '"activityId", "clientKey"'],
  ['SaleReturn', 'SaleReturn_number_key', 'SaleReturn_activityId_number_key', '"activityId", number'],
  ['SaleReturn', 'SaleReturn_clientKey_key', 'SaleReturn_activityId_clientKey_key', '"activityId", "clientKey"'],
  ['Purchase', 'Purchase_number_key', 'Purchase_activityId_number_key', '"activityId", number'],
  ['PurchaseReturn', 'PurchaseReturn_number_key', 'PurchaseReturn_activityId_number_key', '"activityId", number'],
  ['ExpenseCategory', 'ExpenseCategory_name_key', 'ExpenseCategory_activityId_name_key', '"activityId", name'],
  ['Party', 'Party_kind_name_key', 'Party_activityId_kind_name_key', '"activityId", kind, name'],
];

/** A link between two shop tables now carries the activity too, so one activity can never point at another's row. */
const FK_SWAPS: Array<[table: string, oldName: string, newName: string]> = [
  ['Expense', 'Expense_categoryId_fkey', 'Expense_activityId_categoryId_fkey'],
  ['Expense', 'Expense_shiftId_fkey', 'Expense_activityId_shiftId_fkey'],
  ['Item', 'Item_categoryId_fkey', 'Item_activityId_categoryId_fkey'],
  ['ItemImage', 'ItemImage_itemId_fkey', 'ItemImage_activityId_itemId_fkey'],
  ['ItemUnit', 'ItemUnit_itemId_fkey', 'ItemUnit_activityId_itemId_fkey'],
  ['PartyEntry', 'PartyEntry_partyId_fkey', 'PartyEntry_activityId_partyId_fkey'],
  ['PartyEntry', 'PartyEntry_shiftId_fkey', 'PartyEntry_activityId_shiftId_fkey'],
  ['Purchase', 'Purchase_shiftId_fkey', 'Purchase_activityId_shiftId_fkey'],
  ['Purchase', 'Purchase_supplierId_fkey', 'Purchase_activityId_supplierId_fkey'],
  ['PurchaseLine', 'PurchaseLine_itemId_fkey', 'PurchaseLine_activityId_itemId_fkey'],
  ['PurchaseLine', 'PurchaseLine_purchaseId_fkey', 'PurchaseLine_activityId_purchaseId_fkey'],
  ['PurchaseReturn', 'PurchaseReturn_purchaseId_fkey', 'PurchaseReturn_activityId_purchaseId_fkey'],
  ['PurchaseReturnLine', 'PurchaseReturnLine_purchaseLineId_fkey', 'PurchaseReturnLine_activityId_purchaseLineId_fkey'],
  ['PurchaseReturnLine', 'PurchaseReturnLine_returnId_fkey', 'PurchaseReturnLine_activityId_returnId_fkey'],
  ['Sale', 'Sale_partyId_fkey', 'Sale_activityId_partyId_fkey'],
  ['Sale', 'Sale_shiftId_fkey', 'Sale_activityId_shiftId_fkey'],
  ['SaleLine', 'SaleLine_itemId_fkey', 'SaleLine_activityId_itemId_fkey'],
  ['SaleLine', 'SaleLine_saleId_fkey', 'SaleLine_activityId_saleId_fkey'],
  ['SaleReturn', 'SaleReturn_saleId_fkey', 'SaleReturn_activityId_saleId_fkey'],
  ['SaleReturnLine', 'SaleReturnLine_returnId_fkey', 'SaleReturnLine_activityId_returnId_fkey'],
  ['SaleReturnLine', 'SaleReturnLine_saleLineId_fkey', 'SaleReturnLine_activityId_saleLineId_fkey'],
  ['StockAlert', 'StockAlert_itemId_fkey', 'StockAlert_activityId_itemId_fkey'],
  ['StockMove', 'StockMove_itemId_fkey', 'StockMove_activityId_itemId_fkey'],
];

const COMPOSITE_KEY_TABLES = [
  'Category', 'Item', 'StockMove', 'Shift', 'Sale', 'LoyaltyEvent', 'LoyaltyReset', 'SaleLine', 'SaleReturn', 'SaleReturnLine',
  'StockAlert', 'Purchase', 'PurchaseLine', 'PurchaseReturn', 'PurchaseReturnLine', 'ExpenseCategory', 'Expense', 'ItemUnit', 'Party', 'PartyEntry', 'AuditLog',
];

const ACTIVITY_DDL = `CREATE TABLE IF NOT EXISTS "Activity" (
  "id" SERIAL NOT NULL,
  "name" TEXT NOT NULL,
  "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "Activity_pkey" PRIMARY KEY ("id")
)`;

/** A bare client for the migration: it runs before the tables match this version, so it only sends raw SQL. */
async function withClient<T>(url: string, fn: (c: Sql) => Promise<T>): Promise<T> {
  const c = new PrismaClient({ datasources: { db: { url } } });
  await c.$connect();
  try { return await fn(new Sql(c)); } finally { await c.$disconnect(); }
}

/** The two calls the migration needs, so the file does not depend on a second database library. */
class Sql {
  constructor(private prisma: PrismaClient) {}
  async query(sql: string, params: unknown[] = []): Promise<{ rowCount: number; rows: any[] }> {
    const text = sql.trim();
    const reads = /^(SELECT|WITH)\b/i.test(text) || /\bRETURNING\b/i.test(text);
    if (!reads) { const n = await this.prisma.$executeRawUnsafe(sql, ...params); return { rowCount: n, rows: [] }; }
    const rows = await this.prisma.$queryRawUnsafe(sql, ...params) as any[];
    return { rowCount: rows.length, rows };
  }
}

async function tableExists(c: Sql, table: string): Promise<boolean> {
  const r = await c.query('SELECT 1 FROM information_schema.tables WHERE table_schema = current_schema() AND table_name = $1', [table]);
  return r.rowCount === 1;
}

/** Runs before the schema is pushed: creates the activity table, the backfill column, and gets the old keys out of the way. */
export async function prepareActivities(url: string): Promise<{ tables: number; uniques: number; fks: number }> {
  return withClient(url, async c => {
    await c.query(ACTIVITY_DDL);
    await c.query('INSERT INTO "Activity" ("name") SELECT $1 WHERE NOT EXISTS (SELECT 1 FROM "Activity")', [FIRST_ACTIVITY]);
    let tables = 0;
    for (const t of SCOPED_TABLES) {
      if (!(await tableExists(c, t))) continue;
      // DEFAULT 1 only here: it fills the rows that already exist, and finishActivities() removes it again
      await c.query(`ALTER TABLE "${t}" ADD COLUMN IF NOT EXISTS "activityId" INTEGER NOT NULL DEFAULT 1`);
      tables++;
    }
    let uniques = 0;
    for (const [t, oldName, newName, columns] of UNIQUE_SWAPS) {
      if (!(await tableExists(c, t))) continue;
      await c.query(`DROP INDEX IF EXISTS "${oldName}"`);
      await c.query(`CREATE UNIQUE INDEX IF NOT EXISTS "${newName}" ON "${t}" (${columns})`);
      uniques++;
    }
    // the composite (activityId, id) keys the new foreign keys point at: made here, with the names Prisma expects,
    // so the schema push finds them and never asks for the data-loss flag
    for (const t of COMPOSITE_KEY_TABLES) {
      if (!(await tableExists(c, t))) continue;
      await c.query(`CREATE UNIQUE INDEX IF NOT EXISTS "${t}_activityId_id_key" ON "${t}" ("activityId", "id")`);
      uniques++;
    }
    if (await tableExists(c, 'ItemImage')) {
      await c.query('CREATE UNIQUE INDEX IF NOT EXISTS "ItemImage_activityId_itemId_key" ON "ItemImage" ("activityId", "itemId")');
      uniques++;
    }
    let fks = 0;
    for (const [t, oldName] of FK_SWAPS) {
      if (!(await tableExists(c, t))) continue;
      await c.query(`ALTER TABLE "${t}" DROP CONSTRAINT IF EXISTS "${oldName}"`);
      fks++;
    }
    return { tables, uniques, fks };
  });
}

/**
 * Runs after the schema is pushed: the temporary default goes away, so the database refuses a row
 * with no activity. A fresh install gets its first activity row here.
 */
export async function finishActivities(url: string): Promise<{ defaultsDropped: number; activities: number }> {
  return withClient(url, async c => {
    await c.query(ACTIVITY_DDL);
    await c.query('INSERT INTO "Activity" ("name") SELECT $1 WHERE NOT EXISTS (SELECT 1 FROM "Activity")', [FIRST_ACTIVITY]);
    // the old shop-wide counters become activity 1's counters: the next invoice must continue after the last one, never restart at 1
    if (await tableExists(c, 'Counter')) {
      for (const n of ['sale', 'return', 'purchase', 'purchase_return']) {
        await c.query('UPDATE "Counter" SET name = $2 WHERE name = $1 AND NOT EXISTS (SELECT 1 FROM "Counter" WHERE name = $2)', [n, `${n}:1`]);
      }
    }
    let defaultsDropped = 0;
    for (const t of SCOPED_TABLES) {
      if (!(await tableExists(c, t))) continue;
      await c.query(`ALTER TABLE "${t}" ALTER COLUMN "activityId" DROP DEFAULT`);
      defaultsDropped++;
    }
    const left = await activityColumnDefaults(url);
    const withDefault = Object.entries(left).filter(([, has]) => has).map(([t]) => t);
    if (withDefault.length) throw new Error(`لم يتم إلغاء القيمة الافتراضية للنشاط في الجداول: ${withDefault.join(', ')}`);
    const r = await c.query('SELECT count(*)::int AS n FROM "Activity"');
    return { defaultsDropped, activities: r.rows[0].n as number };
  });
}

/** Which scoped tables still carry a DEFAULT on activityId. The check that proves a write must name its activity. */
export async function activityColumnDefaults(url: string): Promise<Record<string, boolean>> {
  return withClient(url, async c => {
    const r = await c.query(
      `SELECT table_name, column_default FROM information_schema.columns
       WHERE table_schema = current_schema() AND column_name = 'activityId'`);
    const out: Record<string, boolean> = {};
    for (const t of SCOPED_TABLES) out[t] = false;
    for (const row of r.rows) if (row.column_default !== null) out[row.table_name as string] = true;
    return out;
  });
}

/** `node dist/common/activities-migration.js prepare|finish` - the same steps the server runs at startup, for CI. */
if (require.main === module) {
  const step = process.argv[2];
  const url = process.env.DATABASE_URL ?? '';
  if (!url) { console.error('DATABASE_URL مطلوب'); process.exit(1); }
  const run = step === 'prepare' ? prepareActivities(url) : step === 'finish' ? finishActivities(url) : null;
  if (!run) { console.error('استخدم prepare أو finish'); process.exit(1); }
  run.then(r => console.log(step, JSON.stringify(r))).catch(e => { console.error(e?.message ?? e); process.exit(1); });
}
