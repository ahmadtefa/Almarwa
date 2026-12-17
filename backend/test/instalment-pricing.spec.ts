import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * سعر التقسيط: التكلفة × (1 + نسبة الشهر × عدد الشهور). النسبة من الإعدادات كافتراضي،
 * وتتعدل للصنف لوحده. السعر بيتحسب على السيرفر، والشاشة مش بتبعت سعر تقسيط.
 */
describe('instalment pricing', () => {
  let app: INestApplication, db: PrismaService, h: any;
  let owner = '', partyId = 0, itemId = 0, plainItem = 0;
  const A = (t: string) => ({ Authorization: `Bearer ${t}` });
  const inDays = (n: number) => new Date(Date.now() + n * 86400000).toISOString();

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "Installment","InstallmentPlan","AuditLog","PartyEntry","SaleReturnLine","SaleReturn","SaleLine","Sale","StockMove","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    let token = l.body.token;
    if (l.body.mustChangePassword) { await request(h).post('/auth/change-password').set(A(token)).send({ oldPassword: 'admin1234', newPassword: 'admin1234x' }).expect(201);
      token = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234x' })).body.token; }
    owner = token;
    // تكلفة 200 جنيه: نسبة الشهر 5% و6 شهور = 260 جنيه
    itemId = (await request(h).post('/items').set(A(owner)).send({ name: 'شنطة', pricePiasters: 30000, costPiasters: 20000 })).body.id;
    plainItem = (await request(h).post('/items').set(A(owner)).send({ name: 'حزام', pricePiasters: 15000, costPiasters: 10000 })).body.id;
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId, qty: 50 }).expect(201);
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: plainItem, qty: 50 }).expect(201);
    partyId = (await request(h).post('/parties').set(A(owner)).send({ name: 'علي حسن', kind: 'CUSTOMER', phone: '01000000009' })).body.id;
    await request(h).post('/shift/open').set(A(owner)).send({ floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('النسبة الافتراضية من الإعدادات: 5% للشهر × 6 شهور = التكلفة + 30%', async () => {
    const s = await request(h).post('/sales').set(A(owner)).send({ lines: [{ itemId, qty: 1, priceList: 'INSTALMENT' }], installmentMonths: 6,
      cashPiasters: 10000, partyId, installments: { count: 4, every: 'MONTH', firstDueAt: inDays(30) } }).expect(201);
    const sale = await request(h).get(`/sales/${s.body.number}`).set(A(owner)).expect(200);
    expect(sale.body.lines[0].unitPricePiasters).toBe(26000); // 200 + 30%
    expect(sale.body.totalPiasters).toBe(26000);
    expect(s.body.creditPiasters).toBe(16000);
    const plan = (await request(h).get(`/installments?partyId=${partyId}`).set(A(owner)).expect(200)).body[0];
    expect(plan.installments.map((i: any) => i.amountPiasters)).toEqual([4000, 4000, 4000, 4000]);
  });

  it('نسبة الصنف تغلب نسبة الإعدادات', async () => {
    await request(h).put(`/items/${plainItem}`).set(A(owner)).send({ name: 'حزام', pricePiasters: 15000, marginInstMonthlyPct: 10 }).expect(200);
    const s = await request(h).post('/sales').set(A(owner)).send({ lines: [{ itemId: plainItem, qty: 2, priceList: 'INSTALMENT' }], installmentMonths: 6,
      cashPiasters: 0, partyId, installments: { count: 2, every: 'MONTH', firstDueAt: inDays(30) } }).expect(201);
    const sale = await request(h).get(`/sales/${s.body.number}`).set(A(owner)).expect(200);
    // 100 جنيه × (1 + 10% × 6) = 160 جنيه × 2 قطعة
    expect(sale.body.lines[0].unitPricePiasters).toBe(16000);
    expect(sale.body.totalPiasters).toBe(32000);
  });

  it('عدد شهور غلط بيوقف الفاتورة برسالة عربية', async () => {
    const r = await request(h).post('/sales').set(A(owner)).send({ lines: [{ itemId, qty: 1, priceList: 'INSTALMENT' }], installmentMonths: 0,
      cashPiasters: 0, partyId, installments: { count: 2, every: 'MONTH', firstDueAt: inDays(30) } });
    expect(r.status).toBe(400);
    expect(r.body.message).toContain('شهور');
  });

  it('الشاشة بتبعت السعر اللي عرضته: التقسيط مش بيتحسب تغيير سعر', async () => {
    // سعر الرف 300، وسعر التقسيط 260: لو اتقارن بسعر الرف كانت الفاتورة هتترفض PRICE_CHANGED
    const s = await request(h).post('/sales').set(A(owner)).send({ lines: [{ itemId, qty: 1, priceList: 'INSTALMENT', unitPricePiasters: 30000 }], installmentMonths: 6,
      cashPiasters: 0, partyId, installments: { count: 2, every: 'MONTH', firstDueAt: inDays(30) } }).expect(201);
    const sale = await request(h).get(`/sales/${s.body.number}`).set(A(owner)).expect(200);
    expect(sale.body.lines[0].unitPricePiasters).toBe(26000);
  });

  it('البيع الكاش زي ما هو: نفس الصنف بسعره العادي', async () => {
    const s = await request(h).post('/sales').set(A(owner)).send({ lines: [{ itemId, qty: 1 }], cashPiasters: 30000 }).expect(201);
    const sale = await request(h).get(`/sales/${s.body.number}`).set(A(owner)).expect(200);
    expect(sale.body.lines[0].unitPricePiasters).toBe(30000);
    expect(sale.body.totalPiasters).toBe(30000);
  });
});
