import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/** Owner UAT day (Rafeeq file): 10 sales + 1 return, numbers hand-computed in the file. */
describe('UAT supermarket day', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '';
  const A = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
  });
  afterAll(async () => { await app.close(); });

  it('matches 1066 / 22 / 1044 / 711 / 333 / 38 / 1173 and stock table', async () => {
    const mk = async (name: string, price: number, qty: number, weight = false) => {
      const it = (await request(h).post('/items').set(A()).send({ name, pricePiasters: price, costPiasters: 0, unitType: weight ? 'WEIGHT' : 'PIECE' }).expect(201)).body;
      await request(h).post('/stock/receive').set(A()).send({ itemId: it.id, qty }).expect(201);
      return it.id as number;
    };
    const rice = await mk('أرز', 3800, 40), oil = await mk('زيت', 9250, 24), tea = await mk('شاي', 4500, 30), sugar = await mk('سكر', 3000, 30),
      milk = await mk('لبن', 4000, 30), tom = await mk('طماطم', 1250, 20000, true), banana = await mk('موز', 2400, 15000, true);
    await request(h).post('/shift/open').set(A()).send({ floatPiasters: 50000 }).expect(201);
    let k = 0;
    const sale = async (lines: any[], o: any) => (await request(h).post('/sales').set(A()).send({ lines, clientKey: `u${k++}`, ...o }).expect(201)).body;
    const s1 = await sale([{ itemId: rice, qty: 2 }], { cashPiasters: 7600 });
    await sale([{ itemId: oil, qty: 1 }], { cashPiasters: 9250 });
    await sale([{ itemId: oil, qty: 1 }], { cashPiasters: 0, cardPiasters: 9250 });
    await sale([{ itemId: rice, qty: 1 }, { itemId: oil, qty: 1 }], { discountPiasters: 1000, cashPiasters: 12050 });
    await sale([{ itemId: banana, qty: 1250 }, { itemId: tom, qty: 800 }], { cashPiasters: 4000 });
    await sale([{ itemId: tea, qty: 2 }, { itemId: sugar, qty: 1 }], { discountPiasters: 1200, cashPiasters: 0, cardPiasters: 10800 });
    await sale([{ itemId: milk, qty: 2 }, { itemId: sugar, qty: 2 }], { cashPiasters: 14000 });
    await sale([{ itemId: rice, qty: 3 }, { itemId: tea, qty: 1 }], { cashPiasters: 15900 });
    await sale([{ itemId: milk, qty: 1 }, { itemId: oil, qty: 1 }], { cashPiasters: 0, cardPiasters: 13250 });
    await sale([{ itemId: tea, qty: 1 }, { itemId: rice, qty: 1 }], { cashPiasters: 8300 });
    const line = s1.lines[0];
    await request(h).post(`/sales/${s1.number}/return`).set(A()).send({ lines: [{ saleLineId: line.id, qty: 1 }], reason: 'اختبار', clientKey: 'r1' }).expect(201);
    // returning more than what is left is refused
    expect((await request(h).post(`/sales/${s1.number}/return`).set(A()).send({ lines: [{ saleLineId: line.id, qty: 2 }], reason: 'اختبار', clientKey: 'r2' })).status).toBe(400);
    const stock = async (id: number) => (await db.item.findUnique({ where: { id } }))!.stock;
    expect([await stock(rice), await stock(oil), await stock(tea), await stock(sugar), await stock(milk), await stock(tom), await stock(banana)]).toEqual([34, 20, 26, 27, 27, 19200, 13750]);
    const today = new Date().toLocaleDateString('en-CA');
    const day = (await request(h).get(`/reports/by-day?from=${today}&to=${today}`).set(A()).expect(200)).body;
    console.log('UAT by-day ' + JSON.stringify(day.totals ?? day));
    const sales = await db.sale.findMany();
    expect(sales.length).toBe(10);
    const sum = (f: (x: any) => number) => sales.reduce((a, x) => a + f(x), 0);
    expect(sum(x => x.subtotalPiasters)).toBe(106600);
    expect(sum(x => x.discountPiasters)).toBe(2200);
    expect(sum(x => x.totalPiasters)).toBe(104400);
    expect(sum(x => x.cashPiasters - x.changePiasters)).toBe(71100);
    expect(sum(x => x.cardPiasters)).toBe(33300);
    const ret = await db.saleReturn.findMany();
    expect(ret.length).toBe(1); expect(ret.reduce((a, r) => a + r.refundCashPiasters, 0)).toBe(3800);
    const close = await request(h).post('/shift/close').set(A()).send({ countedPiasters: 117300 }).expect(201);
    expect(close.body.expectedPiasters).toBe(117300); expect(close.body.differencePiasters).toBe(0);
  });
});

describe('expenses', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '', cash = '';
  const A = (t: string) => ({ Authorization: `Bearer ${t}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "Expense","ExpenseCategory","SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    await request(h).post('/users').set(A(tok)).send({ username: 'k', password: 'cashier123', fullName: 'ك', role: 'CASHIER' }).expect(201);
    await db.user.updateMany({ data: { mustChangePassword: false } });
    cash = (await request(h).post('/auth/login').send({ username: 'k', password: 'cashier123' })).body.token;
  });
  afterAll(async () => { await app.close(); });

  it('ready categories, own category, drawer vs outside expense, shift close, reports, cashier refused', async () => {
    const cats = (await request(h).get('/expenses/categories').set(A(tok)).expect(200)).body;
    expect(cats.map((c: any) => c.name)).toEqual(['إيجار', 'مرتبات', 'مياه', 'كهرباء', 'إنترنت', 'مواصلات', 'صيانة', 'أخرى']);
    const mine = (await request(h).post('/expenses/categories').set(A(tok)).send({ name: 'نظافة' }).expect(201)).body;
    expect((await request(h).post('/expenses/categories').set(A(tok)).send({ name: 'نظافة' })).status).toBe(409);
    // drawer expense without an open shift is refused with a fix
    const noShift = await request(h).post('/expenses').set(A(tok)).send({ categoryId: cats[2].id, amountPiasters: 5000, fromDrawer: true });
    expect(noShift.status).toBe(400); expect(noShift.body.fix).toContain('وردية');
    await request(h).post('/shift/open').set(A(tok)).send({ floatPiasters: 100000 }).expect(201);
    const today = new Date().toLocaleDateString('en-CA');
    const e1 = (await request(h).post('/expenses').set(A(tok)).send({ categoryId: cats[2].id, amountPiasters: 5000, fromDrawer: true, note: 'مياه' }).expect(201)).body;
    await request(h).post('/expenses').set(A(tok)).send({ categoryId: cats[0].id, amountPiasters: 300000, fromDrawer: false, date: today }).expect(201);
    await request(h).post('/expenses').set(A(tok)).send({ categoryId: mine.id, amountPiasters: 2000, fromDrawer: false }).expect(201);
    expect((await request(h).post('/expenses').set(A(tok)).send({ categoryId: cats[0].id, amountPiasters: 0 })).status).toBe(400);
    expect((await request(h).post('/expenses').set(A(tok)).send({ amountPiasters: 100 })).status).toBe(400);
    const list = (await request(h).get(`/expenses?from=${today}&to=${today}`).set(A(tok)).expect(200)).body;
    expect(list.totalPiasters).toBe(307000);
    expect(list.byCategory.length).toBe(3); expect(list.byMonth[0].totalPiasters).toBe(307000);
    const rep = (await request(h).get(`/reports/by-day?from=${today}&to=${today}`).set(A(tok)).expect(200)).body;
    expect(rep.totals.expensesPiasters).toBe(307000);
    expect(rep.totals.profitAfterExpensesPiasters).toBe(rep.totals.profitPiasters - 307000);
    // only the drawer expense lowers the drawer: 1000.00 - 50.00 = 950.00
    const close = await request(h).post('/shift/close').set(A(tok)).send({ countedPiasters: 95000 }).expect(201);
    expect(close.body.expectedPiasters).toBe(95000); expect(close.body.differencePiasters).toBe(0);
    // after the shift is closed the drawer expense cannot be deleted; an outside one can
    expect((await request(h).delete(`/expenses/${e1.id}`).set(A(tok))).status).toBe(409);
    const outside = (await db.expense.findFirst({ where: { fromDrawer: false } }))!;
    await request(h).delete(`/expenses/${outside.id}`).set(A(tok)).expect(200);
    // cashier cannot see or add expenses
    expect((await request(h).get('/expenses').set(A(cash))).status).toBe(403);
    expect((await request(h).post('/expenses').set(A(cash)).send({ categoryId: cats[0].id, amountPiasters: 100 })).status).toBe(403);
    // backup keeps expenses
    const b = await request(h).post('/backup/now').set(A(tok)).expect(201);
    expect(b.body.rows.Expense).toBe(2);
  });
});

describe('selling units', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '';
  const A = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "ItemUnit","Expense","ExpenseCategory","SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
  });
  afterAll(async () => { await app.close(); });

  it('carton = 12 pieces: price per unit, stock in pieces, return, report, barcode, validation', async () => {
    const it = (await request(h).post('/items').set(A()).send({ name: 'مياه', barcode: '111', pricePiasters: 500, costPiasters: 300 }).expect(201)).body;
    await request(h).post('/stock/receive').set(A()).send({ itemId: it.id, qty: 100 }).expect(201);
    const kg = (await request(h).post('/items').set(A()).send({ name: 'طماطم', pricePiasters: 1000, unitType: 'WEIGHT' }).expect(201)).body;
    expect((await request(h).put(`/items/${kg.id}/units`).set(A()).send({ units: [{ name: 'صندوق', factor: 5, pricePiasters: 100 }] })).status).toBe(400);
    for (const bad of [{ name: '', factor: 12, pricePiasters: 5000 }, { name: 'كرتونة', factor: 1, pricePiasters: 5000 }, { name: 'كرتونة', factor: 12, pricePiasters: 0 }, { name: 'كرتونة', factor: 12, pricePiasters: 5000, barcode: '111' }])
      expect((await request(h).put(`/items/${it.id}/units`).set(A()).send({ units: [bad] })).status).toBe(400);
    const us = (await request(h).put(`/items/${it.id}/units`).set(A()).send({ units: [{ name: 'كرتونة', factor: 12, pricePiasters: 5400, barcode: '222' }] }).expect(200)).body;
    expect(us.length).toBe(1);
    expect((await request(h).get('/items/barcode/222').set(A()).expect(200)).body.sellUnit.factor).toBe(12);
    expect((await request(h).get('/items').set(A()).expect(200)).body.find((x: any) => x.id === it.id).units[0].name).toBe('كرتونة');
    await request(h).post('/shift/open').set(A()).send({ floatPiasters: 0 }).expect(201);
    // 2 cartons (54.00 each) + 3 pieces (5.00 each) = 123.00; stock 100 - 24 - 3 = 73
    const sale = (await request(h).post('/sales').set(A()).send({ lines: [{ itemId: it.id, qty: 2, unitId: us[0].id, unitPricePiasters: 5400 }, { itemId: it.id, qty: 3 }], cashPiasters: 12300, clientKey: 'un-1' }).expect(201)).body;
    expect(sale.totalPiasters).toBe(12300);
    expect(sale.lines[0].unitName).toBe('كرتونة'); expect(sale.lines[0].unitFactor).toBe(12); expect(sale.lines[1].unitFactor).toBe(1);
    expect((await db.item.findUnique({ where: { id: it.id } }))!.stock).toBe(73);
    // a wrong unit or a changed price is refused
    expect((await request(h).post('/sales').set(A()).send({ lines: [{ itemId: it.id, qty: 1, unitId: 999 }], cashPiasters: 9999999 })).status).toBe(409);
    expect((await request(h).post('/sales').set(A()).send({ lines: [{ itemId: it.id, qty: 1, unitId: us[0].id, unitPricePiasters: 5000 }], cashPiasters: 9999999 })).status).toBe(409);
    // not enough pieces for 7 cartons (84 > 73)
    expect((await request(h).post('/sales').set(A()).send({ lines: [{ itemId: it.id, qty: 7, unitId: us[0].id }], cashPiasters: 9999999 })).status).toBe(400);
    // return one carton: 54.00 back, stock +12
    const ret = (await request(h).post(`/sales/${sale.number}/return`).set(A()).send({ lines: [{ saleLineId: sale.lines[0].id, qty: 1 }], reason: 'x', clientKey: 'un-r' }).expect(201)).body;
    expect(ret.refundPiasters).toBe(5400); expect(ret.lines[0].name).toContain('كرتونة');
    expect((await db.item.findUnique({ where: { id: it.id } }))!.stock).toBe(85);
    const today = new Date().toLocaleDateString('en-CA');
    const bi = (await request(h).get(`/reports/by-item?from=${today}&to=${today}`).set(A()).expect(200)).body.rows[0];
    expect(bi.qty).toBe(27); expect(bi.returnedQty).toBe(12);       // base pieces
    expect(bi.totalPiasters).toBe(12300);
    expect(bi.profitPiasters).toBe(12300 - (2 * 3600 + 3 * 300)); // cost 3.00 per piece, 36.00 per carton
    // unit list survives backup and restore
    await request(h).post('/shift/close').set(A()).send({ countedPiasters: 0 }).expect(201);
    const bk = (await request(h).post('/backup/now').set(A()).expect(201)).body;
    expect(bk.rows.ItemUnit).toBe(1);
    await request(h).post('/backup/restore').set(A()).send({ file: bk.file }).expect(201);
    expect(await db.itemUnit.count()).toBe(1);
  });
});

describe('customer and supplier accounts', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '', cash = '';
  const A = (t: string) => ({ Authorization: `Bearer ${t}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "PartyEntry","Party","ItemUnit","Expense","ExpenseCategory","SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    await request(h).post('/users').set(A(tok)).send({ username: 'k', password: 'cashier123', fullName: 'ك', role: 'CASHIER' }).expect(201);
    await db.user.updateMany({ data: { mustChangePassword: false } });
    cash = (await request(h).post('/auth/login').send({ username: 'k', password: 'cashier123' })).body.token;
  });
  afterAll(async () => { await app.close(); });

  it('credit sale, return offsets debt first, payments, statement, supplier, drawer, cashier limits', async () => {
    const it = (await request(h).post('/items').set(A(tok)).send({ name: 'صنف', pricePiasters: 10000, costPiasters: 6000 }).expect(201)).body;
    await request(h).post('/stock/receive').set(A(tok)).send({ itemId: it.id, qty: 50 }).expect(201);
    const cust = (await request(h).post('/parties').set(A(tok)).send({ name: 'أحمد', phone: '01012345678' }).expect(201)).body;
    const sup = (await request(h).post('/parties').set(A(tok)).send({ name: 'مورد', kind: 'SUPPLIER' }).expect(201)).body;
    expect((await request(h).post('/parties').set(A(tok)).send({ name: 'أحمد' })).status).toBe(409);
    await request(h).post('/shift/open').set(A(tok)).send({ floatPiasters: 10000 }).expect(201);
    // unpaid rest without a customer is still refused
    expect((await request(h).post('/sales').set(A(tok)).send({ lines: [{ itemId: it.id, qty: 3 }], cashPiasters: 5000, clientKey: 'p0' })).status).toBe(400);
    // 3 x 100.00 = 300.00, pays 50.00 now, 250.00 on account
    const s = (await request(h).post('/sales').set(A(tok)).send({ lines: [{ itemId: it.id, qty: 3 }], cashPiasters: 5000, partyId: cust.id, clientKey: 'p1' }).expect(201)).body;
    expect(s.creditPiasters).toBe(25000);
    let st = (await request(h).get(`/parties/${cust.id}`).set(A(tok)).expect(200)).body;
    expect([st.boughtPiasters, st.paidPiasters, st.remainingPiasters]).toEqual([30000, 5000, 25000]);
    // customer pays 100.00 into the drawer: remaining 150.00
    await request(h).post(`/parties/${cust.id}/entry`).set(A(tok)).send({ amountPiasters: 10000, fromDrawer: true }).expect(201);
    expect((await request(h).post(`/parties/${cust.id}/entry`).set(A(tok)).send({ amountPiasters: 99999999 })).status).toBe(400);
    // returns one piece (100.00): cancels debt first, no money goes back
    const ret = (await request(h).post(`/sales/${s.number}/return`).set(A(tok)).send({ lines: [{ saleLineId: s.lines[0].id, qty: 1 }], reason: 'x', clientKey: 'p-r' }).expect(201)).body;
    expect(ret.refundPiasters).toBe(10000); expect(ret.refundCashPiasters).toBe(0);
    st = (await request(h).get(`/parties/${cust.id}`).set(A(tok)).expect(200)).body;
    expect([st.boughtPiasters, st.paidPiasters, st.remainingPiasters]).toEqual([20000, 15000, 5000]);
    // supplier: bought 500.00 on account, pays 200.00 from the drawer, remaining 300.00
    await request(h).post(`/parties/${sup.id}/entry`).set(A(tok)).send({ kind: 'PURCHASE', amountPiasters: 50000 }).expect(201);
    await request(h).post(`/parties/${sup.id}/entry`).set(A(tok)).send({ amountPiasters: 20000, fromDrawer: true }).expect(201);
    const ss = (await request(h).get(`/parties/${sup.id}`).set(A(tok)).expect(200)).body;
    expect([ss.boughtPiasters, ss.paidPiasters, ss.remainingPiasters]).toEqual([50000, 20000, 30000]);
    // drawer: 100.00 float + 50.00 sale + 100.00 from customer - 200.00 to supplier = 50.00
    const close = (await request(h).post('/shift/close').set(A(tok)).send({ countedPiasters: 5000 }).expect(201)).body;
    expect(close.expectedPiasters).toBe(5000);
    // cashier: can list customers (names only), cannot see statements, create accounts or sell on credit
    expect((await request(h).get('/parties?kind=CUSTOMER').set(A(cash)).expect(200)).body[0]).toEqual({ id: cust.id, name: 'أحمد', phone: '01012345678', kind: 'CUSTOMER', purchasesPiasters: expect.any(Number) });
    expect((await request(h).get(`/parties/${cust.id}`).set(A(cash))).status).toBe(403);
    expect((await request(h).post('/parties').set(A(cash)).send({ name: 'x' })).status).toBe(403);
    await request(h).post('/shift/open').set(A(cash)).send({ floatPiasters: 0 }).expect(201);
    expect((await request(h).post('/sales').set(A(cash)).send({ lines: [{ itemId: it.id, qty: 1 }], cashPiasters: 0, partyId: cust.id, clientKey: 'p2' })).status).toBe(403);
    // backup keeps accounts
    await request(h).post('/shift/close').set(A(cash)).send({ countedPiasters: 0 }).expect(201);
    const bk = (await request(h).post('/backup/now').set(A(tok)).expect(201)).body;
    expect(bk.rows.Party).toBe(2); expect(bk.rows.PartyEntry).toBe(3);
  });
});
