import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/** Inventory cost: weighted average, with line discounts, invoice charges and returns at the cost the goods left with. */
describe('inventory cost accuracy', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '', sup = 0, A = 0;
  const au = () => ({ Authorization: `Bearer ${tok}` });
  const item = async (id = A) => (await db.item.findUnique({ where: { id } }))!;
  const value = async () => (await request(h).get('/reports/stock-value').set(au()).expect(200)).body.stockValueAtCostPiasters as number;
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","Shift","Item","Party","PartyEntry","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    tok = l.body.token;
    if (l.body.mustChangePassword) { await request(h).post('/auth/change-password').set(au()).send({ oldPassword: 'admin1234', newPassword: 'Almarwa-2026-x' }).expect(201); tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'Almarwa-2026-x' })).body.token; }
    sup = (await request(h).post('/parties').set(au()).send({ name: 'مورد', kind: 'SUPPLIER' }).expect(201)).body.id;
    A = (await request(h).post('/items').set(au()).send({ name: 'زيت', barcode: '7001', pricePiasters: 6000, costPiasters: 3000 }).expect(201)).body.id;
    await request(h).post('/stock/receive').set(au()).send({ itemId: A, qty: 100 }).expect(201);
    await request(h).post('/shift/open').set(au()).send({ floatPiasters: 100000 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('start: 100 at 30.00, value 3000.00', async () => {
    expect((await item()).stock).toBe(100); expect((await item()).costPiasters).toBe(3000); expect(await value()).toBe(300000);
  });

  it('a line discount and the invoice charges enter the cost; void takes the same landed cost back out', async () => {
    // 50 x 40.00 = 2000.00, line discount 10.00, freight 5.00 -> landed 1995.00 / 50 = 39.90 each; avg = (3000 + 1995) / 150 = 33.30
    const p = (await request(h).post('/purchases').set(au()).send({ supplierId: sup, chargesPiasters: 500, lines: [{ itemId: A, qty: 50, costPiasters: 4000, lineDiscountPiasters: 1000 }] }).expect(201)).body;
    expect(p.totalPiasters).toBe(199500);
    expect((await item()).stock).toBe(150); expect((await item()).costPiasters).toBe(3330);
    expect(await value()).toBe(499500); // 150 x 33.30, exactly the money spent plus what was there
    await request(h).post(`/purchases/${p.number}/void`).set(au()).send({ reason: 'تجربة' }).expect(201);
    expect((await item()).stock).toBe(100); expect((await item()).costPiasters).toBe(3000); expect(await value()).toBe(300000);
    // buy it again for the next cases (invoice 2)
    await request(h).post('/purchases').set(au()).send({ supplierId: sup, chargesPiasters: 500, lines: [{ itemId: A, qty: 50, costPiasters: 4000, lineDiscountPiasters: 1000 }] }).expect(201);
    expect((await item()).costPiasters).toBe(3330);
  });

  it('charges are shared by line value across items', async () => {
    const B = (await request(h).post('/items').set(au()).send({ name: 'سكر', barcode: '7002', pricePiasters: 3000, costPiasters: 0 }).expect(201)).body.id;
    const C = (await request(h).post('/items').set(au()).send({ name: 'رز', barcode: '7003', pricePiasters: 3000, costPiasters: 0 }).expect(201)).body.id;
    // B 10 x 10.00 = 100.00, C 30 x 10.00 = 300.00, freight 40.00 -> B gets 10.00 (11.00 each), C gets 30.00 (11.00 each)
    await request(h).post('/purchases').set(au()).send({ supplierId: sup, chargesPiasters: 4000, lines: [{ itemId: B, qty: 10, costPiasters: 1000 }, { itemId: C, qty: 30, costPiasters: 1000 }] }).expect(201);
    expect((await item(B)).costPiasters).toBe(1100); expect((await item(C)).costPiasters).toBe(1100);
  });

  it('a sale return re-enters at the cost it was sold with, and the average is recalculated', async () => {
    // now 150 at 33.30. sell 10 (snapshot 33.30)
    const s = (await request(h).post('/sales').set(au()).send({ lines: [{ itemId: A, qty: 10 }] }).expect(201)).body;
    expect(s.lines[0].unitCostPiasters).toBe(3330);
    expect((await item()).stock).toBe(140);
    // cost moves: 100 more at 50.00 -> (140 x 33.30 + 100 x 50.00) / 240 = 40.2583 -> 40.26
    await request(h).post('/purchases').set(au()).send({ supplierId: sup, lines: [{ itemId: A, qty: 100, costPiasters: 5000 }] }).expect(201);
    expect((await item()).costPiasters).toBe(4026);
    // return the 10: (240 x 40.26 + 10 x 33.30) / 250 = 39.98 (the old behaviour left it at 40.26)
    await request(h).post(`/sales/${s.number}/return`).set(au()).send({ reason: 'تجربة' }).expect(201);
    expect((await item()).stock).toBe(250); expect((await item()).costPiasters).toBe(3998);
    const mv = await db.stockMove.findMany({ where: { itemId: A, type: 'RETURN' } });
    expect(mv.length).toBe(1); expect(mv[0].qty).toBe(10);
  });

  it('a void of a sale returns the goods at the sold cost too', async () => {
    const before = await item();
    const s = (await request(h).post('/sales').set(au()).send({ lines: [{ itemId: A, qty: 5 }] }).expect(201)).body;
    expect((await item()).costPiasters).toBe(before.costPiasters); // selling never moves the average
    await request(h).post('/purchases').set(au()).send({ supplierId: sup, lines: [{ itemId: A, qty: 10, costPiasters: 6000 }] }).expect(201);
    const mid = await item();
    await request(h).post(`/sales/${s.number}/void`).set(au()).send({ reason: 'غلط' }).expect(201);
    const after = await item();
    expect(after.stock).toBe(mid.stock + 5);
    expect(after.costPiasters).toBe(Math.round((mid.stock * mid.costPiasters + 5 * s.lines[0].unitCostPiasters) / (mid.stock + 5)));
  });

  it('stocktake and write-off change quantity only, never the cost', async () => {
    const c0 = (await item()).costPiasters, st = (await item()).stock;
    await request(h).post('/stock/count').set(au()).send({ itemId: A, counted: st - 3 });
    await request(h).post('/stock/write-off').set(au()).send({ itemId: A, qty: 2, reason: 'تالف' });
    expect((await item()).costPiasters).toBe(c0);
  });

  it('a purchase return takes the units out at their landed cost', async () => {
    const D = (await request(h).post('/items').set(au()).send({ name: 'شاي', barcode: '7004', pricePiasters: 9000, costPiasters: 0 }).expect(201)).body.id;
    const p = (await request(h).post('/purchases').set(au()).send({ supplierId: sup, chargesPiasters: 1000, lines: [{ itemId: D, qty: 20, costPiasters: 5000, lineDiscountPiasters: 2000 }] }).expect(201)).body;
    // 20 x 50.00 = 1000.00 - 20.00 + 10.00 = 990.00 -> 49.50 each
    expect((await item(D)).costPiasters).toBe(4950);
    await request(h).post('/purchases').set(au()).send({ supplierId: sup, lines: [{ itemId: D, qty: 20, costPiasters: 6000 }] }).expect(201); // (990 + 1200) / 40 = 54.75
    expect((await item(D)).costPiasters).toBe(5475);
    await request(h).post(`/purchases/${p.number}/return`).set(au()).send({ lines: [{ purchaseLineId: p.lines[0].id, qty: 20 }] }).expect(201);
    expect((await item(D)).stock).toBe(20); expect((await item(D)).costPiasters).toBe(6000); // only the 60.00 lot is left
  });
});
