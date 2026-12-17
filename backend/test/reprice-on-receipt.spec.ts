import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * إعادة تسعير البيع مع الاستلام: التكلفة الجديدة × (1 + نسبة ربح البيع).
 * بتشتغل للأصناف اللي سعرها محسوب من النسبة بس، وبتتسجل في سجل تغييرات الأسعار بسبها.
 */
describe('reprice on receipt', () => {
  let app: INestApplication, db: PrismaService, h: any;
  let owner = '';
  const A = (t: string) => ({ Authorization: `Bearer ${t}` });

  const newItem = async (body: any) => (await request(h).post('/items').set(A(owner)).send(body).expect(201)).body;

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "ItemPriceLog","PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleLine","Sale","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    let token = l.body.token;
    if (l.body.mustChangePassword) { await request(h).post('/auth/change-password').set(A(token)).send({ oldPassword: 'admin1234', newPassword: 'admin1234x' }).expect(201);
      token = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234x' })).body.token; }
    owner = token;
  });
  afterAll(async () => { await app.close(); });

  const price = async (id: number) => (await request(h).get('/items?limit=500').set(A(owner)).expect(200)).body.find((i: any) => i.id === id).pricePiasters;

  it('صنف سعره محسوب من النسبة: استلام بتكلفة جديدة يعيد التسعير (100 → 125، استلام 120 → 150)', async () => {
    const it = await newItem({ name: 'شنطة', costPiasters: 10000, pricePiasters: 12500, priceSource: 'AUTO' });
    expect(it.pricePiasters).toBe(12500);
    // استلام ١٠ قطع بتكلفة ١٢٠ (المخزون صفر، فالمتوسط = ١٢٠)
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 10, costPiasters: 12000 }).expect(201);
    expect(await price(it.id)).toBe(15000);
    // السجل: تغيير واحد تلقائي بسببه
    const log = await request(h).get(`/items/${it.id}/price-log`).set(A(owner)).expect(200);
    expect(log.body.length).toBe(1);
    expect(log.body[0].oldPiasters).toBe(12500);
    expect(log.body[0].newPiasters).toBe(15000);
    expect(log.body[0].source).toBe('AUTO');
    expect(log.body[0].note).toContain('استلام');
  });

  it('صنف سعره متعدل بإيد (MANUAL): التكلفة الجديدة ما بتلمسش السعر', async () => {
    const it = await newItem({ name: 'حزام', costPiasters: 10000, pricePiasters: 14000, priceSource: 'MANUAL' });
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 5, costPiasters: 12000 }).expect(201);
    expect(await price(it.id)).toBe(14000);
    const log = await request(h).get(`/items/${it.id}/price-log`).set(A(owner)).expect(200);
    expect(log.body.length).toBe(0);
  });

  it('صنف له نسبة مخصصة: بيحسب بنسبته هو مش بنسبة الإعدادات', async () => {
    const it = await newItem({ name: 'محفظة', costPiasters: 10000, pricePiasters: 11000, priceSource: 'AUTO', marginSalePct: 10 });
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 5, costPiasters: 20000 }).expect(201);
    expect(await price(it.id)).toBe(22000); // 200 + 10%
  });

  it('فاتورة شراء بتعيد التسعير كمان، والتكلفة الواصلة بعد المصاريف', async () => {
    const it = await newItem({ name: 'كوب', costPiasters: 10000, pricePiasters: 12500, priceSource: 'AUTO' });
    await request(h).post('/purchases').set(A(owner)).send({ lines: [{ itemId: it.id, qty: 10, costPiasters: 12000 }], paySource: 'OUTSIDE', paidPiasters: 120000 }).expect(201);
    expect(await price(it.id)).toBe(15000);
    const log = await request(h).get(`/items/${it.id}/price-log`).set(A(owner)).expect(200);
    expect(log.body[0].source).toBe('AUTO');
    expect(log.body[0].note).toContain('فاتورة شراء');
  });

  it('مرتجع الشراء ما بيعيدش التسعير', async () => {
    const it = await newItem({ name: 'طبق', costPiasters: 10000, pricePiasters: 12500, priceSource: 'AUTO' });
    const p = await request(h).post('/purchases').set(A(owner)).send({ lines: [{ itemId: it.id, qty: 10, costPiasters: 12000 }], paySource: 'OUTSIDE', paidPiasters: 120000 }).expect(201);
    const afterReceive = await price(it.id);
    expect(afterReceive).toBe(15000);
    const full = await request(h).get(`/purchases/${p.body.number}`).set(A(owner)).expect(200);
    await request(h).post(`/purchases/${p.body.number}/return`).set(A(owner)).send({ lines: [{ purchaseLineId: full.body.lines[0].id, qty: 5 }], reason: 'بضاعة تالفة' }).expect(201);
    expect(await price(it.id)).toBe(afterReceive); // السعر ما اتغيرش
  });

  it('شاشة الشراء: ملخص «كام صنف سعره هيتغير» قبل الحفظ', async () => {
    const auto = await newItem({ name: 'جزدان', costPiasters: 10000, pricePiasters: 12500, priceSource: 'AUTO' });
    const manual = await newItem({ name: 'كيس', costPiasters: 10000, pricePiasters: 14000, priceSource: 'MANUAL' });
    const r = await request(h).post('/purchases/price-preview').set(A(owner)).send({ lines: [
      { itemId: auto.id, qty: 10, costPiasters: 12000 },
      { itemId: manual.id, qty: 10, costPiasters: 12000 },
    ], paySource: 'OUTSIDE' }).expect(201);
    expect(r.body.count).toBe(1);
    expect(r.body.changes[0].itemId).toBe(auto.id);
    expect(r.body.changes[0].oldPricePiasters).toBe(12500);
    expect(r.body.changes[0].newPricePiasters).toBe(15000);
  });
});
