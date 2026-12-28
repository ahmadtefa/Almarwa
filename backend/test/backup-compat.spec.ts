import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { gzipSync } from 'node:zlib';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { BackupService } from '../src/backup/backup.service';

/**
 * نسخة قديمة (v2 اللي كانت بتتكتب قبل 26/12/2026) مافيهاش التقسيط ولا الجرد ولا براند القسم:
 * - الاسترجاع بيها لازم يعدّي، والجداول اللي الملف مابيعرفهاش تفضل زي ما هي على الجهاز بدل ما تتمسح
 *   (محل عنده خطط تقسيط مايصحّش يخسرها لأنه رجّع نسخة قديمة).
 * - والفاتورة اللي بتشاور على براند مش موجود في الملف مابتوقفش الاسترجاع كله.
 * - ونسخة النشاط مابتشيلش حسابات ولا جرد نشاط تاني، والاسترجاع مابيلمسش النشاط التاني.
 */
describe('a backup file from an older version, and one activity at a time', () => {
  let app: INestApplication, db: PrismaService, bk: BackupService, tok = '', dir = '', extraActivity = 0;
  const h = () => app.getHttpServer();
  const auth = () => ({ Authorization: `Bearer ${tok}`, 'x-activity': '1' });

  // الأبناء قبل الآباء: الأقساط قبل الفواتير، وبنود الجرد قبل الجرد، والحركات قبل الحسابات
  const TABLES = ['SaleLine', 'SaleReturnLine', 'SaleReturn', 'Installment', 'InstallmentPlan', 'Sale', 'StockMove', 'StocktakeLine', 'Stocktake',
    'PurchaseLine', 'Purchase', 'PurchaseReturnLine', 'PurchaseReturn', 'PartyEntry', 'Party', 'Expense', 'ExpenseCategory', 'ItemUnit',
    'ItemImage', 'Item', 'Category', 'ActivityBrand', 'AccountMove', 'AccountTransfer', 'MoneyAccount', 'KayanOp', 'StockAlert', 'StockBatch',
    'Shift', 'DrawerMove', 'ItemPriceLog', 'LoyaltyEvent', 'LoyaltyReset', 'KayanItem', 'CompanyItem', 'CompanyCustomer', 'KayanCount', 'KayanSale', 'KayanReturn'];

  /** the shop of activity 1 starts empty for every test: the same state a restore would put it in */
  const reset = async () => {
    for (const t of TABLES) await db.$executeRawUnsafe(`DELETE FROM "${t}" WHERE "activityId" = 1`);
    await db.$executeRawUnsafe(`DELETE FROM "Counter" WHERE name LIKE '%:1'`);
  };

  /** a shop that has one of everything the backup used to lose: a brand, an instalment plan, a stocktake, a transfer */
  const seed = async () => {
    await request(h()).put('/settings/branding').set(auth()).send({ activityId: 1, name: 'مروه لايت للملابس' }).expect(200);
    const tea = (await request(h()).post('/items').set(auth()).send({ name: 'شاي', barcode: '901', pricePiasters: 1000, costPiasters: 600 }).expect(201)).body;
    await request(h()).post('/stock/receive').set(auth()).send({ itemId: tea.id, qty: 10 }).expect(201);
    const cust = (await request(h()).post('/parties').set(auth()).send({ name: 'عميل تقسيط', kind: 'CUSTOMER', phone: '01000000009' }).expect(201)).body;
    await request(h()).post('/shift/open').set(auth()).send({ floatPiasters: 10_000 }).expect(201);
    await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: tea.id, qty: 4 }], cashPiasters: 0, partyId: cust.id,
      installments: { count: 3, every: 'MONTH', firstDueAt: new Date(Date.now() + 30 * 86400_000).toISOString() } }).expect(201);
    const st = (await request(h()).post('/stocktakes').set(auth()).send({ note: 'جرد آخر اليوم' }).expect(201)).body;
    await request(h()).post(`/stocktakes/${st.number}/lines`).set(auth()).send({ itemId: tea.id, countedQty: 6 }).expect(201);
    const accs = (await request(h()).get('/accounts').set(auth()).expect(200)).body.accounts;
    const safe = accs.find((a: any) => a.type === 'SAFE'), bank = accs.find((a: any) => a.type === 'BANK');
    await request(h()).post(`/accounts/${safe.id}/move`).set(auth()).send({ direction: 'IN', amountPiasters: 50_000, reason: 'إيداع افتتاحي' }).expect(201);
    await request(h()).post('/accounts/transfer').set(auth()).send({ fromAccountId: safe.id, toAccountId: bank.id, amountPiasters: 20_000, reason: 'توريد نقدية للبنك' }).expect(201);
    await db.$executeRawUnsafe(`INSERT INTO "KayanOp" ("activityId", kind, ref, status) VALUES (1, 'sale', '1', 'ok')`);
    await request(h()).post('/shift/close').set(auth()).send({ countedPiasters: 4000 }); // a restore needs the till closed
    return { tea, cust };
  };

  /** writes a file into the backups folder exactly as the program would, and returns its name */
  const put = (name: string, snap: any) => {
    writeFileSync(join(dir, name), gzipSync(Buffer.from(JSON.stringify(snap))));
    return name;
  };
  /** a copy of the snapshot with some tables taken out: what a file written before they existed looks like */
  const without = (snap: any, drop: string[]) => {
    const out: any = { ...snap, data: { ...snap.data } };
    for (const t of drop) delete out.data[t];
    return out;
  };

  beforeAll(async () => {
    dir = mkdtempSync(join(tmpdir(), 'almarwa-compat-'));
    process.env.BACKUP_DIR = dir;
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService); bk = app.get(BackupService);
    await db.$executeRawUnsafe(`TRUNCATE ${TABLES.map(t => `"${t}"`).join(',')},"Counter","Setting","User","AuditLog" RESTART IDENTITY CASCADE`);
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` })
      .send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
  });
  afterAll(async () => {
    if (extraActivity) await db.$executeRawUnsafe(`DELETE FROM "Activity" WHERE id = ${extraActivity}`);
    for (const t of TABLES) await db.$executeRawUnsafe(`DELETE FROM "${t}" WHERE "activityId" = 1`);
    delete process.env.BACKUP_DIR;
    await app.close();
  });

  it('ملف قديم بدون تقسيط ولا جرد ولا براند: بيترجع، والجداول اللي مش في الملف بتفضل زي ما هي', async () => {
    await reset(); await seed();
    const snap: any = await bk.snapshot();
    const old = without(snap, ['ActivityBrand', 'Stocktake', 'StocktakeLine', 'InstallmentPlan', 'Installment', 'AccountTransfer', 'KayanOp']);
    const file = put('almarwa-a1-old-v2.json.gz', old);

    // a change after the file was written, so the restore has something to put back
    await request(h()).post('/items').set(auth()).send({ name: 'سكر', barcode: '902', pricePiasters: 500, costPiasters: 300 }).expect(201);
    expect(await db.item.count()).toBe(2);

    const r = await request(h()).post('/backup/restore').set(auth()).send({ file });
    if (r.status !== 201) throw new Error(`restore ${r.status}: ${JSON.stringify(r.body)}`);
    expect(r.body.restored).toBe(file);
    // الملف ماكانش فيه الجداول دي، والبرنامج بيقول كده بدل ما يسكت
    expect(r.body.notInFile).toEqual(expect.arrayContaining(['InstallmentPlan', 'Installment', 'Stocktake', 'StocktakeLine', 'ActivityBrand']));

    // اللي في الملف رجع (الصنف الزيادة مشي)
    expect(await db.item.count()).toBe(1);
    expect(await db.sale.count()).toBe(1);
    // والخطط والجرد والبراند اللي على الجهاز فضلوا زي ما هم — مكانوش في الملف فمااتمسحوش
    expect(await db.installmentPlan.count()).toBe(1);
    expect(await db.installment.count()).toBe(3);
    expect(await db.stocktake.count()).toBe(1);
    expect(await db.stocktakeLine.count()).toBe(1);
    expect(await db.activityBrand.count()).toBe(1);
    expect(await db.accountTransfer.count()).toBe(1);
    expect(await db.kayanOp.count()).toBe(1);
  });

  it('فاتورة بتشاور على براند مش موجود في الملف: الاسترجاع بيكمل والبراند بيتشال من الفاتورة', async () => {
    await reset(); await seed();
    const snap: any = await bk.snapshot();
    const old = without(snap, ['ActivityBrand']);
    old.data.Sale = old.data.Sale.map((s: any) => ({ ...s, brandId: 999_999 }));
    const file = put('almarwa-a1-old-brand.json.gz', old);

    await request(h()).post('/backup/restore').set(auth()).send({ file }).expect(201);
    expect((await db.sale.findFirst())!.brandId).toBeNull();
    // والبراند اللي على الجهاز مامسحش، فالشاشة لسه عارفة اسم القسم
    expect(await db.activityBrand.count()).toBe(1);
  });

  it('نسخة النشاط مابتشيلش بيانات نشاط تاني، والاسترجاع مابيلمسش النشاط التاني', async () => {
    await reset(); await seed();
    const made = (await request(h()).post('/activities').set(auth()).send({ name: 'فرع تاني' }).expect(201)).body;
    const B = made.activity.id; extraActivity = B;
    await db.$executeRawUnsafe(`INSERT INTO "MoneyAccount" ("activityId", type, name, "balancePiasters") VALUES (${B}, 'SAFE', 'خزنة الفرع', 0)`);
    const accB = ((await db.$queryRawUnsafe(`SELECT id FROM "MoneyAccount" WHERE "activityId" = ${B}`)) as any[])[0].id;
    await db.$executeRawUnsafe(`INSERT INTO "AccountMove" ("activityId", "accountId", at, kind, "amountPiasters", reason, "userId") VALUES (${B}, ${accB}, now(), 'IN', 5000, 'إيداع الفرع', 1)`);
    await db.$executeRawUnsafe(`INSERT INTO "Stocktake" ("activityId", "number", "createdBy") VALUES (${B}, 1, 1)`);
    await db.$executeRawUnsafe(`INSERT INTO "ActivityBrand" ("activityId", name) VALUES (${B}, 'براند الفرع')`);
    await db.$executeRawUnsafe(`INSERT INTO "KayanOp" ("activityId", kind, status) VALUES (${B}, 'sale', 'ok')`);

    const snap: any = await bk.snapshot(); // activity 1
    expect(snap.activityId).toBe(1);
    // الملف فيه صفوف النشاط الأول بس
    expect(snap.data.MoneyAccount.length).toBe(2);
    expect(snap.data.AccountMove.length).toBeGreaterThanOrEqual(3);
    expect(snap.data.Stocktake.length).toBe(1);
    expect(snap.data.ActivityBrand.length).toBe(1);
    expect(snap.data.KayanOp.length).toBe(1);

    const other = async () => {
      const out: any = {};
      for (const t of ['MoneyAccount', 'AccountMove', 'Stocktake', 'ActivityBrand', 'KayanOp'])
        out[t] = ((await db.$queryRawUnsafe(`SELECT count(*)::int AS n FROM "${t}" WHERE "activityId" = ${B}`)) as any[])[0].n;
      return out;
    };
    const before = await other();
    const file = put('almarwa-a1-isolation.json.gz', snap);
    await request(h()).post('/backup/restore').set(auth()).send({ file }).expect(201);

    // نشاط تاني زي ما هو: حسابه وحركته وجرده وبرانده مامسوهش
    expect(await other()).toEqual(before);
    expect(await db.installmentPlan.count()).toBe(1);
    // الاستعلام الخام لأن db.stocktake بقت متقيّدة بالنشاط الحالي، وإحنا عايزين عدد النشاطين
    expect(Number((((await db.$queryRawUnsafe('SELECT count(*)::int AS n FROM "Stocktake"')) as any[])[0]).n)).toBe(2); // واحد للنشاط الأول وواحد للتاني
  });
});
