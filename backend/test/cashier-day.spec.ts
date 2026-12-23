import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

// إقفال الكاشير اليومي: مبيعات ونقدي ومرتجع لكل كاشير، والدرج المتوقع والمعدود والفرق
describe('daily cashier close report', () => {
  let app: INestApplication, tok = '', cashierTok = '';
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    await app.get(PrismaService).$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    const cashier = (await request(h()).post('/users').set(A()).send({ username: 'mona', password: 'mona1234567', fullName: 'منى', role: 'CASHIER', perms: ['sell', 'return'] }).expect(201)).body;
    await request(h()).put(`/users/${cashier.id}`).set(A()).send({ pin: '4321' }).expect(200);
    cashierTok = (await request(h()).post('/auth/switch').send({ userId: cashier.id, pin: '4321' }).expect(201)).body.token;
  });
  afterAll(async () => { await app.close(); });

  it('shows each cashier\'s sales, cash, credit and returns, and the drawer over/short', async () => {
    const item = (await request(h()).post('/items').set(A()).send({ name: 'شاي', barcode: '111', pricePiasters: 1000 }).expect(201)).body;
    await request(h()).post('/stock/receive').set(A()).send({ itemId: item.id, qty: 100 }).expect(201);
    const customer = (await request(h()).post('/parties').set(A()).send({ kind: 'CUSTOMER', name: 'عميل آجل', phone: '01000000001' }).expect(201)).body;

    // الكاشير: وردية فتحت بفكة 2000، باعت نقدي وكارت، ورجّعت واحدة، وقفلت ناقص 500
    await request(h()).post('/shift/open').set({ Authorization: `Bearer ${cashierTok}` }).send({ floatPiasters: 2000 }).expect(201);
    const s1 = (await request(h()).post('/sales').set({ Authorization: `Bearer ${cashierTok}` }).send({ lines: [{ itemId: item.id, qty: 2 }], cashPiasters: 5000 }).expect(201)).body;
    await request(h()).post('/sales').set({ Authorization: `Bearer ${cashierTok}` }).send({ lines: [{ itemId: item.id, qty: 1 }], cardPiasters: 1000 }).expect(201);
    await request(h()).post(`/sales/${s1.number}/return`).set({ Authorization: `Bearer ${cashierTok}` }).send({ lines: [{ saleLineId: s1.lines[0].id, qty: 1 }], reason: 'عيب' }).expect(201);
    const shift = (await request(h()).get('/shift/summary').set({ Authorization: `Bearer ${cashierTok}` }).expect(200)).body;
    expect(shift.expectedPiasters).toBe(3000); // فكة 2000 + نقدي 2000 - مرتجع نقدي 1000
    await request(h()).post('/shift/close').set({ Authorization: `Bearer ${cashierTok}` }).send({ countedPiasters: shift.expectedPiasters - 500 }).expect(201);

    // صاحب المحل: وردية تانية، فيها فاتورة آجلة على العميل، وقفلها مظبوط
    await request(h()).post('/shift/open').set(A()).send({ floatPiasters: 0 }).expect(201);
    await request(h()).post('/sales').set(A()).send({ lines: [{ itemId: item.id, qty: 3 }], partyId: customer.id, cashPiasters: 0 }).expect(201);
    const s2 = (await request(h()).get('/shift/summary').set(A()).expect(200)).body;
    await request(h()).post('/shift/close').set(A()).send({ countedPiasters: s2.expectedPiasters }).expect(201);

    const r = await request(h()).get('/reports/cashier-day').set(A()).expect(200);
    const mona = r.body.rows.find((x: any) => x.name === 'منى');
    const owner = r.body.rows.find((x: any) => x.name !== 'منى');
    expect(mona.count).toBe(2);
    expect(mona.salesPiasters).toBe(3000);
    expect(mona.cashPiasters).toBe(2000);   // 5000 نقدي - 3000 باقي
    expect(mona.cardPiasters).toBe(1000);
    expect(mona.creditPiasters).toBe(0);
    expect(mona.returnsPiasters).toBe(1000);
    expect(mona.expectedPiasters).toBe(3000);
    expect(mona.countedPiasters).toBe(2500);
    expect(mona.differencePiasters).toBe(-500); // عجز ٥ جنيه
    expect(owner.creditPiasters).toBe(3000);
    expect(owner.differencePiasters).toBe(0);
    expect(r.body.totals.count).toBe(3);
    expect(r.body.totals.salesPiasters).toBe(6000);
    expect(r.body.totals.creditPiasters).toBe(3000);
    expect(r.body.totals.differencePiasters).toBe(-500);
    expect(r.body.openShifts).toBe(0);
  });

  it('a day with no sales comes back empty instead of failing, and an open shift is flagged', async () => {
    const empty = await request(h()).get('/reports/cashier-day?date=2020-01-01').set(A()).expect(200);
    expect(empty.body.rows).toEqual([]);
    expect(empty.body.totals.count).toBe(0);
    await request(h()).post('/shift/open').set(A()).send({ floatPiasters: 0 }).expect(201);
    const r = await request(h()).get('/reports/cashier-day').set(A()).expect(200);
    expect(r.body.openShifts).toBe(1);
    expect(r.body.rows.find((x: any) => x.openShifts === 1).countedPiasters).toBe(0);
    const bad = await request(h()).get('/reports/cashier-day?date=4-12-2026').set(A());
    expect(bad.status).toBe(400); expect(bad.body.fix).toContain('التقويم');
  });
});
