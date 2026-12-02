import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

const ms = async (f: () => Promise<any>) => { const t = Date.now(); const r = await f(); return [Date.now() - t, r] as const; };

describe('speed and power-cut safety', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '';
  const A = () => ({ Authorization: `Bearer ${tok}` });
  const out: string[] = [];
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    void l;
  });
  afterAll(async () => { console.log('PERF ' + out.join(' | ')); await app.close(); });

  jest.setTimeout(120000);
  it('5000 items: search by name and by barcode stay fast', async () => {
    await db.item.createMany({ data: Array.from({ length: 5000 }, (_, i) => ({ name: `صنف رقم ${i} شاي`, barcode: `62${String(i).padStart(11, '0')}`, unit: 'قطعة', unitType: 'PIECE' as const, pricePiasters: 1000 + i, costPiasters: 500, stock: 100, activityId: 1 })) });
    const [t1, r1] = await ms(() => request(h).get('/items?q=' + encodeURIComponent('رقم 4999')).set(A()));
    const [t2, r2] = await ms(() => request(h).get('/items/barcode/6200000004999').set(A()));
    const [t3, r3] = await ms(() => request(h).get('/items?limit=500&q=' + encodeURIComponent('شاي')).set(A()));
    out.push(`search-name ${t1}ms`, `barcode ${t2}ms`, `search-broad(5000) ${t3}ms`);
    expect(r3.body.length).toBe(500); expect(r1.status).toBe(200); expect(r2.status).toBe(200);
    expect(t1).toBeLessThan(1000); expect(t2).toBeLessThan(1000); expect(t3).toBeLessThan(3000);
  });

  it('80-line invoice, then 300 invoices in one shift, close, and reports', async () => {
    await db.shift.updateMany({ where: { closedAt: null }, data: { closedAt: new Date() } });
    await request(h).post('/shift/open').set(A()).send({ floatPiasters: 0 }).expect(201);
    const ids = (await db.item.findMany({ take: 80, orderBy: { id: 'asc' } })).map(i => i.id);
    const [t80, r80] = await ms(() => request(h).post('/sales').set(A()).send({ lines: ids.map(id => ({ itemId: id, qty: 1 })), cashPiasters: 10_000_000, clientKey: 'big-80' }));
    expect(r80.status).toBe(201); expect(r80.body.lines.length).toBe(80);
    const [t300] = await ms(async () => { for (let k = 0; k < 300; k++) await request(h).post('/sales').set(A()).send({ lines: [{ itemId: ids[k % 80], qty: 1 }], cashPiasters: 10_000_000, clientKey: `s-${k}` }).expect(201); });
    const [tc, rc] = await ms(() => request(h).post('/shift/close').set(A()).send({ countedPiasters: 0 }));
    expect(rc.status).toBe(201);
    const today = new Date().toISOString().slice(0, 10);
    const [tr] = await ms(async () => { for (const p of ['by-day', 'by-item', 'by-cashier', 'shifts', 'stock-value']) await request(h).get(`/reports/${p}?from=${today}&to=${today}`).set(A()).expect(200); });
    out.push(`80-line-sale ${t80}ms`, `300-sales ${t300}ms (${Math.round(t300 / 300)}ms each)`, `shift-close(301 sales) ${tc}ms`, `5-reports ${tr}ms`);
    expect(t80).toBeLessThan(2000); expect(tc).toBeLessThan(3000);
  });

  it('power cut mid-sale: nothing half-posted, no number burned, retry does not duplicate', async () => {
    await db.shift.updateMany({ where: { closedAt: null }, data: { closedAt: new Date() } });
    await request(h).post('/shift/open').set(A()).send({ floatPiasters: 0 }).expect(201);
    const a = (await db.item.findFirst({ where: { name: { contains: 'رقم 100 ' } } }))!, b = (await db.item.findFirst({ where: { name: { contains: 'رقم 101 ' } } }))!;
    await db.item.update({ where: { id: b.id }, data: { stock: 0 } });
    const before = { sales: await db.sale.count(), moves: await db.stockMove.count(), stockA: (await db.item.findUnique({ where: { id: a.id } }))!.stock, counter: (await db.counter.findUnique({ where: { name: 'sale:1' } }))!.value };
    // second line fails after the first was already processed: the whole invoice must roll back
    const bad = await request(h).post('/sales').set(A()).send({ lines: [{ itemId: a.id, qty: 1 }, { itemId: b.id, qty: 1 }], cashPiasters: 100000, clientKey: 'cut-1' });
    expect(bad.status).toBe(400);
    expect(await db.sale.count()).toBe(before.sales);
    expect(await db.stockMove.count()).toBe(before.moves);
    expect((await db.item.findUnique({ where: { id: a.id } }))!.stock).toBe(before.stockA);
    expect((await db.counter.findUnique({ where: { name: 'sale:1' } }))!.value).toBe(before.counter); // no receipt number burned
    // client never saw the reply (power cut) and sends the same invoice again: one sale only
    const ok1 = await request(h).post('/sales').set(A()).send({ lines: [{ itemId: a.id, qty: 1 }], cashPiasters: 100000, clientKey: 'cut-2' });
    const ok2 = await request(h).post('/sales').set(A()).send({ lines: [{ itemId: a.id, qty: 1 }], cashPiasters: 100000, clientKey: 'cut-2' });
    expect(ok1.status).toBe(201); expect(ok2.body.number).toBe(ok1.body.number);
    expect(await db.sale.count()).toBe(before.sales + 1);
    expect((await db.item.findUnique({ where: { id: a.id } }))!.stock).toBe(before.stockA - 1);
    // every sale has exactly its stock moves
    const orphans = await db.$queryRawUnsafe<any[]>(`SELECT m.id FROM "StockMove" m WHERE m.type='SALE' AND m."refSaleId" IS NULL`);
    expect(orphans.length).toBe(0);
  });
});
