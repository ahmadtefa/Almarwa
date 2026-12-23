import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

describe('cashier sees the shift totals and what the drawer should hold', () => {
  let app: INestApplication, db: PrismaService, h: any, owner = '', cashier = '', itemId = 0;
  const A = (t: string) => ({ Authorization: `Bearer ${t}` });
  const post = (t: string, url: string, body: any = {}) => request(h).post(url).set(A(t)).send(body);
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","PartyEntry","Expense","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    owner = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    await post(owner, '/users', { username: 'c1', password: 'passw0rd1!', fullName: 'كاشير', job: 'CASHIER' }).expect(201);
    await db.user.updateMany({ data: { mustChangePassword: false } });
    cashier = (await request(h).post('/auth/login').send({ username: 'c1', password: 'passw0rd1!' })).body.token;
    itemId = (await post(owner, '/items', { name: 'شاي', barcode: '111', pricePiasters: 1000, costPiasters: 700 })).body.id;
    await post(owner, '/stock/receive', { itemId, qty: 100 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('totals, cash/card split, change and cash refund are right; expected matches the close', async () => {
    expect((await request(h).get('/shift/summary').set(A(cashier)).expect(200)).body).toEqual({}); // no open shift
    await post(cashier, '/shift/open', { floatPiasters: 10000 }).expect(201);
    await post(cashier, '/sales', { lines: [{ itemId, qty: 2 }], cashPiasters: 2500 }).expect(201); // 20.00, paid 25.00, change 5.00
    const s2 = await post(cashier, '/sales', { lines: [{ itemId, qty: 3 }], cardPiasters: 3000 }).expect(201); // 30.00 card
    let s = (await request(h).get('/shift/summary').set(A(cashier)).expect(200)).body;
    expect(s).toMatchObject({ floatPiasters: 10000, salesCount: 2, salesTotalPiasters: 5000, cashSalesPiasters: 2000, cardSalesPiasters: 3000, cashRefundsPiasters: 0, expectedPiasters: 12000 });
    const first = (await db.sale.findFirst({ orderBy: { number: 'asc' } }))!;
    await post(cashier, `/sales/${first.number}/return`, { reason: 'تغيير رأي' }).expect(201); // 20.00 cash back
    s = (await request(h).get('/shift/summary').set(A(cashier))).body;
    expect(s.cashRefundsPiasters).toBe(2000); expect(s.expectedPiasters).toBe(10000);
    const c = await post(cashier, '/shift/close', { countedPiasters: 9900 }).expect(201);
    expect(c.body.expectedPiasters).toBe(10000); expect(c.body.differencePiasters).toBe(-100); expect(c.body.result).toBe('SHORT');
    expect(c.body.summary.salesTotalPiasters).toBe(5000);
    void s2;
  });

  it('owner can switch it off: the cashier gets a clear 403 and the close stays blind; the owner still sees it', async () => {
    await request(h).put('/settings').set(A(owner)).send({ cashierSeesDrawer: '0' }).expect(200);
    await post(cashier, '/shift/open', { floatPiasters: 5000 }).expect(201);
    const r = await request(h).get('/shift/summary').set(A(cashier)).expect(403);
    expect(r.body.message).toContain('قافل');
    const c = await post(cashier, '/shift/close', { countedPiasters: 5000 }).expect(201);
    expect(c.body.result).toBe('MATCH'); expect(c.body.expectedPiasters).toBeUndefined();
    await post(owner, '/shift/open', { floatPiasters: 100 }).expect(201);
    expect((await request(h).get('/shift/summary').set(A(owner)).expect(200)).body.expectedPiasters).toBe(100);
    await request(h).put('/settings').set(A(owner)).send({ cashierSeesDrawer: 'x' }).expect(400);
  });
});
