import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { KayanService } from '../src/kayan/kayan.service';

/**
 * The till keeps the office in step by itself: a sale or a return goes the moment it is recorded, a
 * connection that comes back sends everything that waited, and the screens follow the shop's data.
 */
describe('the till keeps the office in step without anyone pressing anything', () => {
  let app: INestApplication, db: PrismaService, h: any, kayan: KayanService, tok = '', itemId = 0;
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(auth()).send(body);
  const get = (url: string) => request(h).get(url).set(auth());

  let online = true;
  const sales: any[] = [], returns: any[] = [];
  // The office's own balance for the one item: a sale takes from it, a return puts back, exactly as the
  // payload says. Five sold and two returned must leave three.
  const officeStock = new Map<string, number>([['k-tea', 40]]);
  const move = (lines: any[], sign: number) => { for (const l of lines ?? []) officeStock.set(String(l.itemId), (officeStock.get(String(l.itemId)) ?? 0) + sign * Math.round(Number(l.quantity))); };
  const reply = (status: number, json: any) => ({ status, text: async () => JSON.stringify(json) }) as any;
  const fakeKayan = async (url: any, init: any) => {
    if (!online) throw new Error('fetch failed');
    const path = String(url).replace(/^.*\/api\/v1/, '');
    const body = init?.body ? JSON.parse(init.body) : null;
    if (path === '/pos/pair') return reply(201, { username: 'pos-pos-01', password: 'device-secret', deviceCode: 'POS-01' });
    if (path === '/auth/login') return reply(201, { accessToken: 'kayan-access' });
    if (path === '/pos/bootstrap') return reply(200, {
      company: { id: 'c-1' }, stock: [{ itemId: 'k-tea', quantity: '40.0000' }],
      items: [{ id: 'k-tea', code: 'T1', barcode: '7001', nameAr: 'شاي كيان', salePrice: '12.5000', isActive: true }], cashiers: [],
    });
    if (path === '/pos/sales') {
      sales.push(...body.sales);
      for (const one of body.sales) move(one.lines, -1);
      return reply(201, { sales: body.sales.map((s: any) => ({ clientKey: s.clientKey, status: 'SYNCED', invoiceId: 'inv-1', invoiceNumber: 'SI-1', reason: null, message: null })) });
    }
    if (path === '/pos/returns') {
      returns.push(...body.returns);
      for (const one of body.returns) move(one.lines, +1);
      return reply(201, { returns: body.returns.map((r: any) => ({ clientKey: r.clientKey, status: 'SYNCED', returnId: 'ret-1', returnNumber: 'RT-1', reason: null, message: null })) });
    }
    return reply(404, { message: 'no such route' });
  };

  const until = async (what: () => boolean, ms = 3000) => {
    const end = Date.now() + ms;
    while (Date.now() < end) { if (what()) return true; await new Promise(r => setTimeout(r, 20)); }
    return what();
  };

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService); h = app.getHttpServer(); kayan = app.get(KayanService);
    kayan.fetcher = fakeKayan as any;
    await db.$executeRawUnsafe('TRUNCATE "KayanOp","KayanReturn","KayanCount","KayanItem","KayanSale","LoyaltyEvent","LoyaltyReset","SaleReturnLine","SaleReturn","SaleLine","Sale","Shift","StockMove","StockAlert","ItemUnit","Item","Category","PartyEntry","Party","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    await post('/auth/change-password', { oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    itemId = (await post('/items', { name: 'شاي', barcode: '7001', pricePiasters: 1250, costPiasters: 900 })).body.id;
    await post('/stock/receive', { itemId, qty: 10 }).expect(201);
    await post('/shift/open', { floatPiasters: 0 }).expect(201);
    await post('/kayan/pair', { server: '192.168.1.20:3000', deviceCode: 'POS-01', pairingCode: 'GOOD-CODE' }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('a sale is at the office straight away, with no timer and no button', async () => {
    sales.length = 0;
    const s = await post('/sales', { lines: [{ itemId, qty: 1 }], cashPiasters: 1250 });
    expect(s.status).toBe(201);
    expect(await until(() => sales.length === 1)).toBe(true);
    expect(sales[0].lines).toEqual([{ itemId: 'k-tea', quantity: '1', unitPrice: '12.5000' }]);
  });

  it('a return is at the office straight away too, for the receipt it belongs to', async () => {
    returns.length = 0;
    const sale = await post('/sales', { lines: [{ itemId, qty: 2 }], cashPiasters: 2500 });
    await until(() => sales.length === 2);
    const full = await get(`/sales/${sale.body.number}`);
    const ret = await post(`/sales/${sale.body.number}/return`, { lines: [{ saleLineId: full.body.lines[0].id, qty: 1 }], reason: 'عيب في الصنف', method: 'CASH' });
    expect(ret.status).toBe(201);
    expect(await until(() => returns.length === 1)).toBe(true);
    expect(returns[0].lines).toEqual([{ itemId: 'k-tea', quantity: '1' }]);
    expect(returns[0].saleClientKey).toContain('-L');
  });

  it('what waited while the office was unreachable goes the moment it answers again, without the backoff', async () => {
    online = false;
    sales.length = 0;
    const s = await post('/sales', { lines: [{ itemId, qty: 1 }], cashPiasters: 1250 });
    expect(s.status).toBe(201);
    // the send fails: the sale waits in the queue, with a backoff that would hold it for minutes
    let waiting: any = null;
    for (let i = 0; i < 150 && !waiting; i++) {
      waiting = await db.kayanSale.findFirst({ where: { status: 'PENDING' } });
      if (!waiting) await new Promise((r) => setTimeout(r, 20));
    }
    expect(waiting).not.toBeNull();
    await db.kayanSale.updateMany({ where: { status: 'PENDING' }, data: { tries: 3, lastTryAt: new Date() } });
    online = true;
    // the office is back: the read that notices it flushes the queue at once
    await new Promise((r) => setTimeout(r, 200));
    await kayan.refresh();
    expect(await until(() => sales.length === 1, 5000)).toBe(true);
  });

  it('the screens have a stamp to follow: it changes when a price or a stock move changes', async () => {
    const before = (await get('/data-version')).body.v as string;
    expect(before).toBeTruthy();
    await db.item.update({ where: { id: itemId }, data: { pricePiasters: 1500 } });
    const afterPrice = (await get('/data-version')).body.v as string;
    expect(afterPrice).not.toBe(before);
    await post('/sales', { lines: [{ itemId, qty: 1 }], cashPiasters: 1500 });
    const afterSale = (await get('/data-version')).body.v as string;
    expect(afterSale).not.toBe(afterPrice);
  });

  it('a complete reconcile sends what the office was holding, and reads the office from the top', async () => {
    sales.length = 0;
    const s = await post('/sales', { lines: [{ itemId, qty: 1 }], cashPiasters: 1250 });
    expect(await until(() => sales.length === 1)).toBe(true);
    const row = await db.sale.findFirst({ where: { number: s.body.number } });
    // the office held it, as it does when it is busy: the row waits, and nobody presses anything
    await db.kayanSale.update({ where: { saleId: row!.id }, data: { status: 'HELD', tries: 4, lastTryAt: new Date() } });
    const res = await post('/kayan/full-sync');
    expect(res.status).toBe(201);
    expect(sales.length).toBe(2);
    expect((await db.kayanSale.findUnique({ where: { saleId: row!.id } }))!.status).toBe('SYNCED');
    const ops = await db.kayanOp.findMany({ where: { kind: 'full' }, orderBy: { id: 'desc' } });
    expect(ops[0]?.status).toBe('ok');
  });

  it('a run of failures makes the till reconcile everything by itself', async () => {
    await db.kayanOp.deleteMany({ where: { kind: 'full' } });
    // a complete reconcile that just ran is not repeated on the next read: the test starts from «none yet»
    await db.setting.deleteMany({ where: { key: 'kayanLastFullSync' } });
    online = false;
    for (let i = 0; i < 5; i++) await kayan.refresh();
    online = true;
    await kayan.refresh();
    const ops = await db.kayanOp.findMany({ where: { kind: 'full' } });
    expect(ops.length).toBe(1);
    expect(ops[0].status).toBe('ok');
  });

  it('every operation leaves a line: the receipt number, what became of it, and the office reason', async () => {
    const st = await get('/kayan/status');
    const log = (st.body.log ?? []) as any[];
    expect(log.length).toBeGreaterThan(0);
    const ok = log.find((r) => r.kind === 'sale' && r.status === 'ok');
    expect(ok).toBeTruthy();
    expect(String(ok.ref)).toMatch(/^\d+$/);
  });

  it('the queue names a row by its receipt and its date, never by a database id', async () => {
    sales.length = 0;
    const s = await post('/sales', { lines: [{ itemId, qty: 1 }], cashPiasters: 1250 });
    const row = await db.sale.findFirst({ where: { number: s.body.number } });
    await until(() => sales.length === 1);
    await db.kayanSale.update({ where: { saleId: row!.id }, data: { status: 'REFUSED', reason: 'STOCK_SHORT', message: 'المخزون في المروه مش كافي.' } });
    const st = await get('/kayan/status');
    const refused = (st.body.queue as any[]).find((q) => q.saleId === row!.id);
    expect(refused.number).toBe(s.body.number);
    expect(refused.at).toBeTruthy();
    await db.kayanSale.update({ where: { saleId: row!.id }, data: { status: 'SYNCED' } });
  });

  it('five sold and two returned leave three at the office', async () => {
    // the office's own balance counts the movement: five out of the shelf, two back on it
    officeStock.set('k-tea', 0);
    const sale = await post('/sales', { lines: [{ itemId, qty: 5 }], cashPiasters: 6250 });
    expect(await until(() => sales.some((x) => x.lines[0].quantity === '5'))).toBe(true);
    const full = await get(`/sales/${sale.body.number}`);
    const ret = await post(`/sales/${sale.body.number}/return`, { lines: [{ saleLineId: full.body.lines[0].id, qty: 2 }], reason: 'مرتجع', method: 'CASH' });
    expect(ret.status).toBe(201);
    expect(await until(() => officeStock.get('k-tea') === -3)).toBe(true);
  });
});
