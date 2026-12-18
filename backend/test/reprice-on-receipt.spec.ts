import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { marginSettings, repriceAfterCost } from '../src/common/reprice';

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

  it('استلام فوق رصيد موجود: المتوسط المرجح 110 والسعر 137.50، والجملة بنسبتها', async () => {
    const it = await newItem({ name: 'شاي', costPiasters: 10000, pricePiasters: 12500, wholesalePricePiasters: 11500, priceSource: 'AUTO' });
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 10, costPiasters: 10000 }).expect(201);
    expect(await price(it.id)).toBe(12500); // التكلفة ما اتغيرتش: مفيش تغيير سعر
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 10, costPiasters: 12000 }).expect(201);
    const row = (await request(h).get('/items?limit=500').set(A(owner)).expect(200)).body.find((i: any) => i.id === it.id);
    expect(row.costPiasters).toBe(11000); // متوسط مرجح
    expect(row.pricePiasters).toBe(13750); // 110 + 25%
    expect(row.wholesalePricePiasters).toBe(12650); // 110 + 15%
    const log = await request(h).get(`/items/${it.id}/price-log`).set(A(owner)).expect(200);
    expect(log.body.length).toBe(1);
    expect(log.body[0].oldPiasters).toBe(12500);
    expect(log.body[0].newPiasters).toBe(13750);
  });

  it('استلام بسعر أقل: السعر ينزل مع المتوسط (90 → 112.50)', async () => {
    const it = await newItem({ name: 'سكر', costPiasters: 10000, pricePiasters: 12500, priceSource: 'AUTO' });
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 10, costPiasters: 10000 }).expect(201);
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 10, costPiasters: 8000 }).expect(201);
    const row = (await request(h).get('/items?limit=500').set(A(owner)).expect(200)).body.find((i: any) => i.id === it.id);
    expect(row.costPiasters).toBe(9000);
    expect(row.pricePiasters).toBe(11250);
  });

  it('استلامين ورا بعض: سطرين في سجل تغييرات الأسعار بالأحدث الأول', async () => {
    const it = await newItem({ name: 'لبن', costPiasters: 10000, pricePiasters: 12500, priceSource: 'AUTO' });
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 10, costPiasters: 10000 }).expect(201);
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 10, costPiasters: 12000 }).expect(201);
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 10, costPiasters: 6000 }).expect(201);
    const log = await request(h).get(`/items/${it.id}/price-log`).set(A(owner)).expect(200);
    expect(log.body.length).toBeGreaterThanOrEqual(2);
    expect(log.body[0].newPiasters).toBeLessThan(log.body[1].newPiasters); // الأحدث الأول
    expect(log.body.every((x: any) => x.source === 'AUTO')).toBe(true);
  });

  it('فاتورة بيع قديمة: مبالغها وسعر سطرها ما بيتغيروش بعد ما التكلفة ترفع السعر', async () => {
    const it = await newItem({ name: 'جبنة', costPiasters: 10000, pricePiasters: 12500, priceSource: 'AUTO' });
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 20, costPiasters: 10000 }).expect(201);
    await request(h).post('/shift/open').set(A(owner)).send({ floatPiasters: 0 }).expect(201);
    const sale = await request(h).post('/sales').set(A(owner)).send({ lines: [{ itemId: it.id, qty: 5 }], cashPiasters: 62500 }).expect(201);
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 10, costPiasters: 12000 }).expect(201);
    // الرصيد 15 بتكلفة 100 + 10 بـ120 = متوسط 108 → السعر 135
    expect(await price(it.id)).toBe(13500);
    const old = await request(h).get(`/sales/${sale.body.number}`).set(A(owner)).expect(200);
    expect(old.body.totalPiasters).toBe(62500);
    expect(old.body.lines[0].unitPricePiasters).toBe(12500);
  });

  it('أمين مخزن: مسموح له يستلم وممنوع يعدّل الصنف، والتسعير التلقائي بيحصل برضه', async () => {
    const it = await newItem({ name: 'زيت', costPiasters: 10000, pricePiasters: 12500, priceSource: 'AUTO' });
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 10, costPiasters: 10000 }).expect(201);
    await request(h).post('/auth/users').set(A(owner)).send({ username: 'storekeeper1', password: 'sk12345678', fullName: 'أمين مخزن', role: 'CASHIER', perms: ['stock_receive'] }).expect(201);
    let t = (await request(h).post('/auth/login').send({ username: 'storekeeper1', password: 'sk12345678' }).expect(201)).body;
    if (t.mustChangePassword) { await request(h).post('/auth/change-password').set(A(t.token)).send({ oldPassword: 'sk12345678', newPassword: 'sk12345678x' }).expect(201);
      t = (await request(h).post('/auth/login').send({ username: 'storekeeper1', password: 'sk12345678x' }).expect(201)).body; }
    const sk = t.token;
    // ممنوع يعدّل الصنف بإيده
    await request(h).put(`/items/${it.id}`).set(A(sk)).send({ pricePiasters: 99900 }).expect(403);
    // لكن الاستلام بيعيد التسعير: الرصيد 10×100 + 10×120 = متوسط 110 → 137.50
    await request(h).post('/stock/receive').set(A(sk)).send({ itemId: it.id, qty: 10, costPiasters: 12000 }).expect(201);
    expect(await price(it.id)).toBe(13750);
    const log = await request(h).get(`/items/${it.id}/price-log`).set(A(owner)).expect(200);
    expect(log.body[0].newPiasters).toBe(13750);
    expect(typeof log.body[0].userId).toBe('number'); // السجل بيقول مين
    expect(log.body[0].at).toBeTruthy(); // وإمتى
  });

  it('صنف بنسبة مخصصة فوق رصيد موجود: النسبة المخصصة بتفضل وبتتحسب على المتوسط الجديد', async () => {
    const it = await newItem({ name: 'حقيبة', costPiasters: 100000, pricePiasters: 140000, priceSource: 'AUTO', marginSalePct: 40 });
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 10, costPiasters: 100000 }).expect(201);
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 10, costPiasters: 120000 }).expect(201);
    // المتوسط 1100 جنيه، والنسبة المخصصة 40% → 1540 (مش 25% من الإعدادات)
    const row = (await request(h).get('/items?limit=500').set(A(owner)).expect(200)).body.find((i: any) => i.id === it.id);
    expect(row.costPiasters).toBe(110000);
    expect(row.pricePiasters).toBe(154000);
    expect(row.marginSalePct).toBe(40); // النسبة المخصصة ما بتتمسحش
  });

  it('الدالة نفسها: بتقرا النسب من الإعدادات وبتعيد التسعير جوه معاملة وبتكتب السجل', async () => {
    const it = await newItem({ name: 'كوب', costPiasters: 10000, pricePiasters: 12500, priceSource: 'AUTO' });
    await db.setting.createMany({ data: [{ key: 'marginSalePct', value: '25' }, { key: 'marginWholesalePct', value: '15' }], skipDuplicates: true });
    const settings = await marginSettings(db);
    expect(settings.sale).toBe('25');
    expect(settings.wholesale).toBe('15');
    // التكلفة اتغيرت (زي ما الاستلام بيعمل) وبعدها بنادي إعادة التسعير مباشرة
    await db.item.update({ where: { id: it.id }, data: { costPiasters: 12000 } });
    const out = await db.$transaction(tx => repriceAfterCost(tx, it.id, 1, 'اختبار مباشر', settings));
    expect(out?.saleMoved).toBe(true);
    expect(out?.saleNew).toBe(15000);
    const log = await request(h).get(`/items/${it.id}/price-log`).set(A(owner)).expect(200);
    expect(log.body[0].note).toBe('اختبار مباشر');
    expect(log.body[0].newPiasters).toBe(15000);
    // لو التكلفة ما اتغيرتش، ما بيعملش حاجة
    const again = await db.$transaction(tx => repriceAfterCost(tx, it.id, 1, 'اختبار مباشر', settings));
    expect(again).toBeNull();
  });
});
