import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { StockService } from '../src/stock/stock.service';

describe('money safety: refunds on the drawer, price change, retry, count race, close validation', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(auth()).send(body);
  let itemId = 0;

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "StockMove","SaleLine","Sale","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    itemId = (await post('/items', { name: 'شاي', barcode: '111', pricePiasters: 1000, costPiasters: 700 })).body.id;
    await post('/stock/receive', { itemId, qty: 100 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  const closeOpen = async () => { const s = await db.shift.findFirst({ where: { closedAt: null } }); if (s) await post('/shift/close', { countedPiasters: 0 }); };

  it('1. cash refund lowers the expected drawer cash (no false shortage); card part is not cash', async () => {
    await closeOpen();
    await post('/shift/open', { floatPiasters: 5000 }).expect(201);
    const a = await post('/sales', { lines: [{ itemId, qty: 2 }], cashPiasters: 2500 }); // total 2000, change 500
    const b = await post('/sales', { lines: [{ itemId, qty: 3 }], cashPiasters: 1000, cardPiasters: 2000 }); // total 3000
    const r1 = await post(`/sales/${a.body.number}/return`);
    expect(r1.body).toMatchObject({ refundPiasters: 2000, refundCashPiasters: 2000, refundCardPiasters: 0 });
    const r2 = await post(`/sales/${b.body.number}/return`);
    expect(r2.body).toMatchObject({ refundPiasters: 3000, refundCashPiasters: 1000, refundCardPiasters: 2000 });
    const c = await post('/shift/close', { countedPiasters: 5000 });
    expect(c.body.expectedPiasters).toBe(5000); // float only: both sales fully refunded
    expect(c.body.differencePiasters).toBe(0);
  });

  it('1b. a refund is counted on the shift that pays it, and needs an open shift', async () => {
    await closeOpen();
    await post('/shift/open', { floatPiasters: 1000 }).expect(201);
    const s = await post('/sales', { lines: [{ itemId, qty: 1 }], cashPiasters: 1000 });
    await post('/shift/close', { countedPiasters: 2000 }).expect(201);
    const noShift = await post(`/sales/${s.body.number}/return`);
    expect(noShift.status).toBe(400); expect(noShift.body.fix).toContain('وردية');
    await post('/shift/open', { floatPiasters: 3000 }).expect(201);
    await post(`/sales/${s.body.number}/return`).expect(201);
    const c = await post('/shift/close', { countedPiasters: 2000 }); // 3000 - 1000 refunded
    expect(c.body.expectedPiasters).toBe(2000); expect(c.body.differencePiasters).toBe(0);
  });

  it('2. price changed after scan: sale refused with new prices, nothing saved, stock untouched', async () => {
    await closeOpen();
    await post('/shift/open', { floatPiasters: 0 }).expect(201);
    const before = await db.item.findUnique({ where: { id: itemId } });
    const salesBefore = await db.sale.count();
    await request(h).put(`/items/${itemId}`).set(auth()).send({ name: 'شاي', pricePiasters: 1200, costPiasters: 700 }).expect(200);
    const r = await post('/sales', { lines: [{ itemId, qty: 1, unitPricePiasters: 1000 }], cashPiasters: 1000 });
    expect(r.status).toBe(409);
    expect(r.body.code).toBe('PRICE_CHANGED');
    expect(r.body.changes[0]).toMatchObject({ itemId, oldPrice: 1000, newPrice: 1200 });
    expect(r.body.message).toContain('اتغير');
    expect(await db.sale.count()).toBe(salesBefore);
    expect((await db.item.findUnique({ where: { id: itemId } }))!.stock).toBe(before!.stock);
    const ok = await post('/sales', { lines: [{ itemId, qty: 1, unitPricePiasters: 1200 }], cashPiasters: 1200 });
    expect(ok.status).toBe(201); expect(ok.body.totalPiasters).toBe(1200);
  });

  it('3. retry with the same key returns the same sale (also when sent at once)', async () => {
    const stock0 = (await db.item.findUnique({ where: { id: itemId } }))!.stock;
    const body = { lines: [{ itemId, qty: 2 }], cashPiasters: 2400, clientKey: 'k-retry-1' };
    const a = await post('/sales', body), b = await post('/sales', body);
    expect(a.status).toBe(201); expect(b.status).toBe(201);
    expect(b.body.number).toBe(a.body.number);
    expect((await db.item.findUnique({ where: { id: itemId } }))!.stock).toBe(stock0 - 2);
    const burst = await Promise.all(Array.from({ length: 6 }, () => post('/sales', { lines: [{ itemId, qty: 1 }], cashPiasters: 1200, clientKey: 'k-burst' })));
    expect(new Set(burst.map(x => x.body.number)).size).toBe(1);
    expect(burst.every(x => x.status === 201)).toBe(true);
    expect(await db.sale.count({ where: { clientKey: 'k-burst' } })).toBe(1);
    expect((await db.item.findUnique({ where: { id: itemId } }))!.stock).toBe(stock0 - 3);
    const nums = (await db.sale.findMany({ select: { number: true }, orderBy: { number: 'asc' } })).map(x => x.number);
    expect(nums).toEqual(nums.map((_, i) => i + 1)); // still gapless after the duplicate attempts
  });

  it('4. stocktake takes the row lock: a sale committed meanwhile cannot make the count stale', async () => {
    const it = (await post('/items', { name: 'سكر', barcode: '222', pricePiasters: 500, costPiasters: 300 })).body;
    await post('/stock/receive', { itemId: it.id, qty: 5 }).expect(201);
    const stock = app.get(StockService);
    let release!: () => void;
    const gate = new Promise<void>(r => (release = r));
    // a sale in flight: it already took 1 piece (uncommitted)
    const sale = db.$transaction(async tx => {
      await tx.item.update({ where: { id: it.id }, data: { stock: { decrement: 1 } } });
      await gate;
    });
    await new Promise(r => setTimeout(r, 300));
    const counting = stock.count(it.id, 10, 1);   // must wait for the sale, then count against 4
    await new Promise(r => setTimeout(r, 300));
    release(); await sale;
    const res: any = await counting;
    expect(res.before).toBe(4); expect(res.diff).toBe(6);
    expect((await db.item.findUnique({ where: { id: it.id } }))!.stock).toBe(10); // exactly the counted number
  });

  it('5. closing needs a valid counted amount and leaves the shift open when it is wrong', async () => {
    for (const bad of [undefined, null, -5, 1.5, 'abc', 1e15]) {
      const r = await post('/shift/close', bad === undefined ? {} : { countedPiasters: bad });
      expect(r.status).toBe(400);
      expect(r.body.what).toContain('الفلوس المعدودة');
      expect(r.body.fix).toContain('لسه مفتوحة');
    }
    expect(await db.shift.count({ where: { closedAt: null } })).toBe(1);
    await post('/shift/close', { countedPiasters: 0 }).expect(201);
  });
});
