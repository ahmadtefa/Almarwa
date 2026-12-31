import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * سعر بيتغيّر بالكمية: الصنف ليه شرائح (من ١٢ بسعر، من ٢٤ بسعر أقل)، والبيع بياخد شريحة الكمية.
 * من غير شرائح = السعر العادي زي ما هو بالظبط. سطر الجملة والتقسيط مابيتغيّروش.
 */
describe('price by quantity', () => {
  let app: INestApplication, db: PrismaService, tok = '', itemId = 0;
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}`, 'x-activity': '1' });
  const sell = (qty: number, extra: any = {}) => request(h()).post('/sales').set(A())
    .send({ lines: [{ itemId, qty, unitPricePiasters: 1_000, ...extra }], cashPiasters: 100_000_000 }).expect(201);

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "Activity","Counter","Setting","User","AuditLog" RESTART IDENTITY CASCADE');
    for (const t of ['SaleLine', 'Sale', 'StockMove', 'PartyEntry', 'Party', 'ItemPriceTier', 'ItemUnit', 'ItemImage', 'Item', 'Category', 'Shift', 'Installment', 'InstallmentPlan']) {
      await db.$executeRawUnsafe(`TRUNCATE "${t}" RESTART IDENTITY CASCADE`);
    }
    await db.$executeRawUnsafe(`INSERT INTO "Activity"(name) VALUES ('النشاط الأساسي')`);
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` })
      .send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    await db.setting.createMany({ data: [{ key: 'setupDone', value: '1' }], skipDuplicates: true });
    itemId = (await request(h()).post('/items').set(A()).send({ name: 'شاي', barcode: '501', pricePiasters: 1_000, wholesalePricePiasters: 800, costPiasters: 600 }).expect(201)).body.id;
    await request(h()).post('/stock/receive').set(A()).send({ itemId, qty: 1_000 }).expect(201);
    await request(h()).post('/shift/open').set(A()).send({ floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('من غير شرائح: السعر العادي زي ما هو', async () => {
    const r = await sell(12);
    expect(r.body.lines[0].unitPricePiasters).toBe(1_000);
  });

  it('شرائح الكمية: ١٢ بسعر ٩.٠٠ و٢٤ بسعر ٨.٠٠', async () => {
    await request(h()).put(`/items/${itemId}/tiers`).set(A())
      .send({ tiers: [{ minQty: 12, pricePiasters: 900 }, { minQty: 24, pricePiasters: 800 }] }).expect(200);
    expect((await sell(5)).body.lines[0].unitPricePiasters).toBe(1_000);
    expect((await sell(12)).body.lines[0].unitPricePiasters).toBe(900);
    expect((await sell(30)).body.lines[0].unitPricePiasters).toBe(800);
  });

  it('الشاشة اللي بتبعت السعر القديم مابتضربش PRICE_CHANGED: السيرفر بيحسب الشريحة', async () => {
    const r = await sell(12, { unitPricePiasters: 1_000 });
    expect(r.status).toBe(201);
    expect(r.body.lines[0].unitPricePiasters).toBe(900);
  });

  it('سطر الجملة بيفضل بسعر الجملة، مش شريحة الكمية', async () => {
    const r = await sell(30, { priceList: 'WHOLESALE' });
    expect(r.body.lines[0].unitPricePiasters).toBe(800);
  });

  it('السعر اللي الكاشير عدّله بإيده بيكسب الشريحة', async () => {
    const r = await sell(12, { overridePricePiasters: 700 });
    expect(r.body.lines[0].unitPricePiasters).toBe(700);
  });

  it('شرائح غلط بترفض برسالة فيها الحل', async () => {
    const one = await request(h()).put(`/items/${itemId}/tiers`).set(A()).send({ tiers: [{ minQty: 1, pricePiasters: 900 }] });
    expect(one.status).toBeGreaterThanOrEqual(400);
    expect(JSON.stringify(one.body)).toContain('٢ أو أكتر');
    const dup = await request(h()).put(`/items/${itemId}/tiers`).set(A()).send({ tiers: [{ minQty: 12, pricePiasters: 900 }, { minQty: 12, pricePiasters: 800 }] });
    expect(dup.status).toBeGreaterThanOrEqual(400);
    expect(JSON.stringify(dup.body)).toContain('بنفس أقل كمية');
  });

  it('قايمة فاضية بترجّع السعر العادي، والقايمة بترجع مع الأصناف', async () => {
    await request(h()).put(`/items/${itemId}/tiers`).set(A()).send({ tiers: [] }).expect(200);
    expect((await sell(24)).body.lines[0].unitPricePiasters).toBe(1_000);
    await request(h()).put(`/items/${itemId}/tiers`).set(A()).send({ tiers: [{ minQty: 24, pricePiasters: 800 }] }).expect(200);
    const list = (await request(h()).get('/items').set(A()).expect(200)).body;
    const row = list.find((x: any) => x.id === itemId);
    expect(row.priceTiers.length).toBe(1);
    expect(row.priceTiers[0].minQty).toBe(24);
  });
});
