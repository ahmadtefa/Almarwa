import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { mkdtempSync, writeFileSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { BackupService } from '../src/backup/backup.service';

/**
 * The backup guard: export a shop that has real data in every business table, wipe it, restore the file, and
 * require that everything is identical (row contents of every table, plus the numbers an owner reads: item count,
 * invoice count, stock balances, stock value, profit and loss, supplier/customer balances).
 * If any number differs, this spec fails and so does the build.
 */
const SCOPED = ['Category', 'Party', 'Item', 'ItemImage', 'ItemUnit', 'ActivityBrand', 'Shift', 'Sale', 'SaleLine', 'SaleReturn', 'SaleReturnLine', 'Purchase', 'PurchaseLine', 'PurchaseReturn', 'PurchaseReturnLine', 'StockMove', 'ExpenseCategory', 'Expense', 'StockAlert', 'StockBatch', 'PartyEntry', 'DrawerMove', 'ItemPriceLog', 'LoyaltyEvent', 'LoyaltyReset', 'KayanItem', 'CompanyItem', 'CompanyCustomer', 'KayanCount', 'KayanSale', 'KayanReturn', 'MoneyAccount', 'AccountTransfer', 'AccountMove', 'Stocktake', 'StocktakeLine', 'InstallmentPlan', 'Installment', 'KayanOp'];
/** The tables this spec adds to the shop and must clean up after itself: another spec may run next in the same process. */
const ADDED = ['ActivityBrand', 'Stocktake', 'StocktakeLine', 'InstallmentPlan', 'Installment', 'MoneyAccount', 'AccountTransfer', 'AccountMove', 'KayanOp'];

describe('backup export, restore on an empty shop, compare', () => {
  let app: INestApplication, db: PrismaService, bk: BackupService, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const h = () => app.getHttpServer();

  beforeAll(async () => {
    process.env.BACKUP_DIR = mkdtempSync(join(tmpdir(), 'almarwa-rt-'));
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService); bk = app.get(BackupService);
    await db.$executeRawUnsafe('TRUNCATE "KayanSale","KayanReturn","KayanCount","KayanItem","CompanyItem","CompanyCustomer","AccountMove","AccountTransfer","MoneyAccount","Installment","InstallmentPlan","StocktakeLine","Stocktake","ActivityBrand","KayanOp","PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","SaleReturnLine","SaleReturn","SaleLine","Sale","StockMove","PartyEntry","Expense","ExpenseCategory","Shift","ItemUnit","ItemImage","Item","Category","Party","Counter","Setting","User","AuditLog" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
  });
  afterAll(async () => {
    // the KAYAN link tables are shared by the other specs: leave them as this spec found them (empty)
    await db.$executeRawUnsafe('TRUNCATE "KayanSale","KayanReturn","KayanCount","KayanItem","CompanyItem","CompanyCustomer"');
    // and the documents this spec added, so the next spec starts on a shop with no stocktakes, instalments or accounts
    // الأبناء قبل الآباء، وجدول واحد في كل جملة (DELETE FROM بتاخد جدول واحد)
    // بعض الجداول مربوطة بـ RESTRICT (مثل ActivityBrand مع Sale)، فنتخطى اللي مش قابل للحذف
    for (const t of [...ADDED].reverse()) {
      try { await db.$executeRawUnsafe(`DELETE FROM "${t}" WHERE "activityId" = 1`); } catch { /* مربوط بصف باقي، سيبها */ }
    }
    await app.close();
  });

  /** every row of every business table as text, hashed per table: identical hash = identical content */
  const fingerprint = async () => {
    const out: Record<string, string> = {};
    for (const t of SCOPED) {
      const r = await db.$queryRawUnsafe(`SELECT count(*)::int AS n, md5(coalesce(string_agg(x::text, '|' ORDER BY x::text), '')) AS h FROM "${t}" x WHERE "activityId" = 1`) as any[];
      out[t] = `${r[0].n}:${r[0].h}`;
    }
    return out;
  };
  const numbers = async () => {
    const get = async (u: string) => (await request(h()).get(u).set(auth()).expect(200)).body;
    const items = await get('/items');
    const stockValue = await get('/reports/stock-value');
    const month = new Date().toISOString().slice(0, 7);
    const pnl = await get(`/reports/pnl?month=${month}`);
    const parties = await get('/parties');
    return {
      items: (Array.isArray(items) ? items : items.items).length,
      invoices: await db.sale.count(),
      purchases: await db.purchase.count(),
      stock: Object.fromEntries((await db.item.findMany({ orderBy: { id: 'asc' } })).map(i => [i.id, i.stock])),
      stockValue, pnl, parties,
      stockMoveSum: (await db.stockMove.aggregate({ _sum: { qty: true } }))._sum.qty,
    };
  };

  it('a shop with sales, returns, purchases, expenses and customer accounts comes back identical', async () => {
    const tea = (await request(h()).post('/items').set(auth()).send({ name: 'شاي ليبتون', barcode: '111', pricePiasters: 1000, costPiasters: 500 }).expect(201)).body;
    const sugar = (await request(h()).post('/items').set(auth()).send({ name: 'سكر', barcode: '222', pricePiasters: 500, costPiasters: 300 }).expect(201)).body;
    const sup = (await request(h()).post('/parties').set(auth()).send({ name: 'مورد الشاي', kind: 'SUPPLIER' }).expect(201)).body;
    const cust = (await request(h()).post('/parties').set(auth()).send({ name: 'عميل آجل', kind: 'CUSTOMER', phone: '01000000001' }).expect(201)).body;
    await request(h()).post('/stock/receive').set(auth()).send({ itemId: tea.id, qty: 10 }).expect(201);
    await request(h()).post('/purchases').set(auth()).send({ supplierId: sup.id, paidPiasters: 3000, lines: [{ itemId: tea.id, qty: 10, costPiasters: 800 }, { itemId: sugar.id, qty: 20, costPiasters: 300 }] }).expect(201);
    // اسم ولوجو القسم (ActivityBrand): الفواتير اللي بعد كده بتحمل رقم الإصدار ده
    await request(h()).put('/settings/branding').set(auth()).send({ activityId: 1, name: 'مروه للشنط' }).expect(200);
    await request(h()).post('/shift/open').set(auth()).send({ floatPiasters: 5000 }).expect(201);
    await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: tea.id, qty: 2 }], cashPiasters: 2500 }).expect(201);
    await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: sugar.id, qty: 3 }], cashPiasters: 500, partyId: cust.id }).expect(201);
    // فاتورة تقسيط: خطة + 3 أقساط في نفس الفاتورة (InstallmentPlan/Installment)
    await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: sugar.id, qty: 6 }], cashPiasters: 0, partyId: cust.id,
      installments: { count: 3, every: 'MONTH', firstDueAt: new Date(Date.now() + 30 * 86400_000).toISOString() } }).expect(201);
    await request(h()).post('/sales/1/return').set(auth()).expect(201);
    const inv = (await request(h()).get('/purchases/1').set(auth()).expect(200)).body;
    await request(h()).post('/purchases/1/return').set(auth()).send({ reason: 'تالف', lines: [{ purchaseLineId: inv.lines[0].id, qty: 2 }] }).expect(201);
    const cat = (await request(h()).get('/expenses/categories').set(auth()).expect(200)).body[0];
    await request(h()).post('/expenses').set(auth()).send({ categoryId: cat.id, amountPiasters: 1500, fromDrawer: true }).expect(201);
    await request(h()).post('/shift/close').set(auth()).send({ countedPiasters: 5000 });

    // محضر جرد مرحّل (Stocktake/StocktakeLine): الرصيد الدفتري والمعدود والفرق
    const st = (await request(h()).post('/stocktakes').set(auth()).send({ note: 'جرد آخر اليوم' }).expect(201)).body;
    await request(h()).post(`/stocktakes/${st.number}/lines`).set(auth()).send({ itemId: tea.id, countedQty: 7 }).expect(201);
    await request(h()).post(`/stocktakes/${st.number}/post`).set(auth()).send({ confirm: true }).expect(201);

    // الخزنة والبنك: إيداع ثم تحويل (AccountTransfer + حركتين في AccountMove)
    const accs = (await request(h()).get('/accounts').set(auth()).expect(200)).body.accounts;
    const safe = accs.find((a: any) => a.type === 'SAFE'), bank = accs.find((a: any) => a.type === 'BANK');
    await request(h()).post(`/accounts/${safe.id}/move`).set(auth()).send({ direction: 'IN', amountPiasters: 50_000, reason: 'إيداع افتتاحي' }).expect(201);
    await request(h()).post('/accounts/transfer').set(auth()).send({ fromAccountId: safe.id, toAccountId: bank.id, amountPiasters: 20_000, reason: 'توريد نقدية للبنك' }).expect(201);

    // سجل عمليات مكتب كيان (KayanOp)
    await db.$executeRawUnsafe(`INSERT INTO "KayanOp" ("activityId", kind, ref, status) VALUES (1, 'sale', '1', 'ok')`);

    // the KAYAN link: a sale and a return still waiting in the queue, a count on its way, copies of the company's item and customer
    await db.$executeRawUnsafe(`INSERT INTO "KayanSale" ("saleId", "activityId", "clientKey", status, tries, "lastTryAt") VALUES (2, 1, 'k-sale-2', 'PENDING', 1, now())`);
    await db.$executeRawUnsafe(`INSERT INTO "KayanReturn" ("returnId", "activityId", "clientKey", status, message) VALUES (1, 1, 'k-ret-1', 'HELD', 'مستنية')`);
    await db.$executeRawUnsafe(`INSERT INTO "KayanCount" ("activityId", "clientKey", status, lines) VALUES (1, 'k-count-1', 'PENDING', '[{"kayanId":"a","counted":3,"delta":-1}]')`);
    await db.$executeRawUnsafe(`INSERT INTO "KayanItem" ("activityId", "kayanId", "itemId") VALUES (1, 'kayan-item-1', ${tea.id})`);
    await db.$executeRawUnsafe(`INSERT INTO "CompanyItem" ("activityId", "kayanId", barcode, "nameAr", "pricePiasters", stock, active, "updatedAt") VALUES (1, 'kayan-item-1', '111', 'صنف المروه', 1000, 7, true, now())`);
    await db.$executeRawUnsafe(`INSERT INTO "CompanyCustomer" ("activityId", "kayanId", "nameAr", phone, active, "updatedAt") VALUES (1, 'kayan-cust-1', 'عميل المروه', '01000000002', true, now())`);

    const before = { fp: await fingerprint(), n: await numbers() };
    for (const t of ['KayanSale', 'KayanReturn', 'KayanCount', 'KayanItem', 'CompanyItem', 'CompanyCustomer']) expect(Number(before.fp[t].split(':')[0])).toBe(1);
    for (const t of ['Item', 'Sale', 'SaleLine', 'StockMove', 'Purchase', 'Expense', 'PartyEntry']) expect(Number(before.fp[t].split(':')[0])).toBeGreaterThan(0);
    // the documents the backup used to leave out are in the shop and in the file
    for (const t of ADDED) expect(Number(before.fp[t].split(':')[0])).toBeGreaterThan(0);
    expect(Number(before.fp.Installment.split(':')[0])).toBe(3);

    // export through the same API calls the app makes, saved under an Arabic file name with spaces
    const made = (await request(h()).post('/backup/now').set(auth()).expect(201)).body;
    const got = (await request(h()).get(`/backup/file/${made.file}`).set(auth()).expect(200)).body;
    const dir = mkdtempSync(join(tmpdir(), 'نسخة احتياطية '));
    const onDisk = join(dir, 'نسخة المروه اليوم.json.gz');
    writeFileSync(onDisk, Buffer.from(got.data, 'base64'));

    // an empty shop: every business row of this activity is gone
    for (const t of [...SCOPED].reverse()) await db.$executeRawUnsafe(`DELETE FROM "${t}" WHERE "activityId" = 1`);
    await db.$executeRawUnsafe(`DELETE FROM "Counter" WHERE name LIKE '%:1'`);
    expect(Number((await fingerprint()).Item.split(':')[0])).toBe(0);

    // import the file from disk and restore it, as the app does
    const imp = (await request(h()).post('/backup/import').set(auth()).send({ data: readFileSync(onDisk).toString('base64') }).expect(201)).body;
    await request(h()).post('/backup/restore').set(auth()).send({ file: imp.file }).expect(201);

    const after = { fp: await fingerprint(), n: await numbers() };
    expect(after.fp).toEqual(before.fp);
    // الخطط والجرد والبراند رجعوا بأرقامهم: قبل كده كانوا بيضيعوا من النسخة
    expect(await db.installmentPlan.count()).toBe(1);
    expect(await db.installment.count()).toBe(3);
    expect(await db.stocktake.count()).toBe(1);
    expect(await db.stocktakeLine.count()).toBe(1);
    expect(await db.activityBrand.count()).toBe(1);
    expect(await db.accountTransfer.count()).toBe(1);
    // the invoice that was waiting for the office is still waiting
    expect((await db.$queryRawUnsafe(`SELECT status FROM "KayanSale" WHERE "clientKey" = 'k-sale-2'`) as any[])[0]?.status).toBe('PENDING');
    expect(after.n).toEqual(before.n);
    // the next invoice number continues from where the shop was (the counter in the file, not a fresh one)
    const counter = Number(((await db.$queryRawUnsafe(`SELECT value FROM "Counter" WHERE name = 'sale:1'`) as any[])[0])?.value ?? 0);
    expect(counter).toBeGreaterThan(0);
    await request(h()).post('/shift/open').set(auth()).send({ floatPiasters: 0 }).expect(201);
    const next = await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: sugar.id, qty: 1 }], cashPiasters: 500 }).expect(201);
    expect(next.body.number).toBe(counter + 1);
  });

  it('a large shop (20,000 items) exports, restores and matches', async () => {
    const A = 1;
    await request(h()).post('/shift/close').set(auth()).send({ countedPiasters: 0 }); // a restore needs the till closed
    await db.$executeRawUnsafe(`INSERT INTO "Item" ("activityId", id, name, "pricePiasters", "costPiasters", stock, active) SELECT ${A}, 1000+g, 'صنف كبير ' || g, 1000, 600, 5, true FROM generate_series(1,20000) g`);
    const before = await fingerprint();
    const t0 = Date.now();
    const made = (await request(h()).post('/backup/now').set(auth()).expect(201)).body;
    await request(h()).post('/backup/restore').set(auth()).send({ file: made.file }).expect(201);
    expect(await fingerprint()).toEqual(before);
    expect(Date.now() - t0).toBeLessThan(110_000);
  }, 120_000);
});
