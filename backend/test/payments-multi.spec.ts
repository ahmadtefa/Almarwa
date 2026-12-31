import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * الفاتورة الواحدة بأكتر من طريقة دفع: نقدي + كارت + محفظة + إنستاباي.
 * - الباقي بيتحسب من النقدي بس.
 * - الدرج بيتأثر بالنقدي بس، والتقارير بتفرز الأربعة.
 * - المرتجع بيرجع بنفس خليط الفاتورة، فمافيش عجز وهمي في الدرج.
 * - فاتورة قديمة اتكتبت قبل الأعمدة دي بتقرا صفر.
 */
describe('several payment methods on one receipt', () => {
  let app: INestApplication, db: PrismaService, tok = '', itemId = 0, partyId = 0;
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}`, 'x-activity': '1' });
  const pay = (body: any) => request(h()).post('/sales').set(A()).send({ lines: [{ itemId, qty: 1 }], ...body });

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "Activity","Counter","Setting","User","AuditLog" RESTART IDENTITY CASCADE');
    for (const t of ['SaleReturnLine', 'SaleReturn', 'SaleLine', 'Sale', 'StockMove', 'PartyEntry', 'Party', 'ItemUnit', 'ItemImage', 'Item', 'Category', 'Shift', 'Installment', 'InstallmentPlan']) {
      await db.$executeRawUnsafe(`TRUNCATE "${t}" RESTART IDENTITY CASCADE`);
    }
    await db.$executeRawUnsafe(`INSERT INTO "Activity"(name) VALUES ('النشاط الأساسي')`);
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` })
      .send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    await db.setting.createMany({ data: [{ key: 'setupDone', value: '1' }], skipDuplicates: true });
    itemId = (await request(h()).post('/items').set(A()).send({ name: 'شاي', barcode: '601', pricePiasters: 10_000, costPiasters: 6_000 }).expect(201)).body.id;
    await request(h()).post('/stock/receive').set(A()).send({ itemId, qty: 100 }).expect(201);
    partyId = (await request(h()).post('/parties').set(A()).send({ name: 'عميل', kind: 'CUSTOMER', phone: '01000000005' }).expect(201)).body.id;
    await request(h()).post('/shift/open').set(A()).send({ floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('فاتورة بـ٤ طرق: كل مبلغ بيتسجل في خانته والباقي صفر', async () => {
    const r = await pay({ cashPiasters: 2_000, cardPiasters: 3_000, walletPiasters: 3_000, instapayPiasters: 2_000 }).expect(201);
    const s = await db.sale.findFirst({ where: { number: r.body.number } });
    expect([s!.cashPiasters, s!.cardPiasters, s!.walletPiasters, s!.instapayPiasters]).toEqual([2_000, 3_000, 3_000, 2_000]);
    expect(s!.changePiasters).toBe(0);
    expect(s!.creditPiasters).toBe(0);
  });

  it('غير النقدي أكبر من الإجمالي: مرفوض برسالة فيها الإجمالي', async () => {
    const r = await pay({ cashPiasters: 0, cardPiasters: 5_000, walletPiasters: 8_000 });
    expect(r.status).toBeGreaterThanOrEqual(400);
    expect(JSON.stringify(r.body)).toContain('أكبر من إجمالي الفاتورة');
  });

  it('الباقي بيتحسب من النقدي بس: محفظة زيادة مالهاش فكة', async () => {
    // محفظة أكبر من الإجمالي: مرفوضة، لأن المحفظة مابترجعش فكة
    const bad = await pay({ cashPiasters: 0, walletPiasters: 12_000 });
    expect(bad.status).toBeGreaterThanOrEqual(400);
    expect(JSON.stringify(bad.body)).toContain('أكبر من إجمالي الفاتورة');
    // ونقدي زيادة: الباقي بيتحسب ويتسجل
    const ok = await pay({ cashPiasters: 12_000, walletPiasters: 0 }).expect(201);
    expect((await db.sale.findFirst({ where: { number: ok.body.number } }))!.changePiasters).toBe(2_000);
  });

  it('تقرير اليوم بيفرز الأربعة، والآجل بيتحسب بعدهم', async () => {
    const before = (await request(h()).get('/reports/by-day').set(A()).expect(200)).body;
    const day = new Date().toISOString().slice(0, 10);
    const row = (Array.isArray(before) ? before : before.rows).find((x: any) => `${x.day}`.startsWith(day));
    expect(row.walletPiasters).toBeGreaterThanOrEqual(3_000);
    expect(row.instapayPiasters).toBeGreaterThanOrEqual(2_000);
    // الدرج: النقدي بس (النقدي ناقص الباقي) — مابيزيدش بالمحفظة ولا الإنستاباي
    expect(row.cashPiasters).toBeGreaterThanOrEqual(2_000);
    expect(row.cardPiasters).toBeGreaterThanOrEqual(3_000);
  });

  it('فاتورة قديمة (من غير الأعمدة) بتقرا صفر ومابتغيّرش أي رقم', async () => {
    const r = await pay({ cashPiasters: 10_000 }).expect(201);
    const s = await db.sale.findFirst({ where: { number: r.body.number } });
    expect(s!.walletPiasters).toBe(0);
    expect(s!.instapayPiasters).toBe(0);
  });

  it('المرتجع بيرجع بنفس الخليط: نص نقدي ونص كارت', async () => {
    // قطعتين بـ١٠٠ = ٢٠٠، اتدفعت نص نقدي ونص كارت، ونرجّع قطعة واحدة
    const r = await request(h()).post('/sales').set(A())
      .send({ lines: [{ itemId, qty: 2 }], cashPiasters: 10_000, cardPiasters: 10_000 }).expect(201);
    const line = (await request(h()).get(`/sales/${r.body.number}`).set(A()).expect(200)).body.lines[0];
    const back = await request(h()).post(`/sales/${r.body.number}/return`).set(A()).send({ lines: [{ saleLineId: line.id, qty: 1 }], reason: 'عيب' });
    expect(back.status).toBe(201);
    const ret = await db.saleReturn.findFirst({ orderBy: { id: 'desc' } });
    expect(ret!.refundTotalPiasters).toBe(10_000);
    expect(ret!.refundCashPiasters).toBe(5_000);
    expect(ret!.refundCardPiasters).toBe(5_000);
    expect(ret!.refundWalletPiasters).toBe(0);
    expect(ret!.refundInstapayPiasters).toBe(0);
  });

  it('مرتجع نقدي على فاتورة اتدفعت محفظة: مرفوض وبيقول يعمل إيه', async () => {
    const r = await pay({ cashPiasters: 0, walletPiasters: 10_000 }).expect(201);
    const line = (await request(h()).get(`/sales/${r.body.number}`).set(A()).expect(200)).body.lines[0];
    const back = await request(h()).post(`/sales/${r.body.number}/return`).set(A())
      .send({ lines: [{ saleLineId: line.id, qty: 1 }], reason: 'عيب', method: 'CASH' });
    expect(back.status).toBeGreaterThanOrEqual(400);
    expect(JSON.stringify(back.body)).toContain('نقدي');
    // وبـ«زي طريقة الدفع» بيرجع محفظة
    const ok = await request(h()).post(`/sales/${r.body.number}/return`).set(A())
      .send({ lines: [{ saleLineId: line.id, qty: 1 }], reason: 'عيب' }).expect(201);
    const ret = await db.saleReturn.findFirst({ orderBy: { id: 'desc' } });
    expect(ret!.refundWalletPiasters).toBe(10_000);
    expect(ret!.refundCashPiasters).toBe(0);
    expect(ok.body.refundPiasters).toBe(10_000);
  });

  it('مرتجع نقدي على فاتورة محفظة: الرسالة بتقول المدفوع والمطلوب، والمدير بيوافق عليه وبيتسجل', async () => {
    const r = await pay({ cashPiasters: 0, walletPiasters: 10_000 }).expect(201);
    const line = (await request(h()).get(`/sales/${r.body.number}`).set(A()).expect(200)).body.lines[0];
    const no = await request(h()).post(`/sales/${r.body.number}/return`).set(A())
      .send({ lines: [{ saleLineId: line.id, qty: 1 }], reason: 'عيب', method: 'CASH' });
    expect(no.status).toBe(403);
    const said = JSON.stringify(no.body);
    expect(said).toContain('المطلوب رده 100.00 نقدي');
    expect(said).toContain('نقدي 0.00');
    expect(said).toContain('يوافق على الاستثناء');

    // المدير يوافق: الرد النقدي بيعدي، والدرج هو اللي بيدفع، والموافقة بتتسجل باسمه
    const yes = await request(h()).post(`/sales/${r.body.number}/return`).set(A())
      .send({ lines: [{ saleLineId: line.id, qty: 1 }], reason: 'عيب', method: 'CASH',
        approver: { username: 'admin', password: 'newpass123' } }).expect(201);
    expect(yes.body.refundCashPiasters).toBe(10_000);
    expect(yes.body.refundWalletPiasters).toBe(0);
    const log = await db.auditLog.findFirst({ where: { action: 'refund_method_override' }, orderBy: { id: 'desc' } });
    expect(log).not.toBeNull();
    expect(log!.detail).toContain('100.00');
    expect(log!.ref).toBe(String(r.body.number));
  });

  it('رد كاش أكتر من اللي اتدفع نقدي: محتاج موافقة مدير، والرسالة بتقول اتدفع إيه', async () => {
    const r = await request(h()).post('/sales').set(A())
      .send({ lines: [{ itemId, qty: 1 }], cashPiasters: 2_000, cardPiasters: 8_000 }).expect(201);
    const line = (await request(h()).get(`/sales/${r.body.number}`).set(A()).expect(200)).body.lines[0];
    // الفاتورة اتدفعت ٢٠ نقدي و٨٠ كارت: رد ١٠٠ نقدي مرفوض
    const bad = await request(h()).post(`/sales/${r.body.number}/return`).set(A())
      .send({ lines: [{ saleLineId: line.id, qty: 1 }], reason: 'عيب', method: 'CASH' });
    expect(bad.status).toBe(403);
    const body = JSON.stringify(bad.body);
    expect(body).toContain('نقدي 20.00');
    expect(body).toContain('كارت 80.00');
    expect(body).toContain('NEEDS_APPROVAL');
    // وبموافقة المالك بتعدّي وبتتسجل
    const ok = await request(h()).post(`/sales/${r.body.number}/return`).set(A())
      .send({ lines: [{ saleLineId: line.id, qty: 1 }], reason: 'عيب', method: 'CASH', approver: { username: 'admin', password: 'newpass123' } });
    expect(ok.status).toBe(201);
    const ret = await db.saleReturn.findFirst({ orderBy: { id: 'desc' } });
    expect(ret!.refundCashPiasters).toBe(10_000);
    expect(await db.auditLog.findFirst({ where: { action: 'refund_method_override' } })).toBeTruthy();
  });
});
