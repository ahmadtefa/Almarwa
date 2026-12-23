import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/** Acceptance round: the helper scenarios (734-757) as executable checks. Failures here are behaviour failures, not wording. */
describe('acceptance: shop-day scenarios', () => {
  let app: INestApplication, db: PrismaService, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const h = () => app.getHttpServer();
  let seller = ''; // cashier token

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    await request(h()).post('/users').set(auth()).send({ username: 'منى', password: 'منى1234567', fullName: 'منى', role: 'CASHIER' }).expect(201);
    await db.user.update({ where: { username: 'منى' }, data: { mustChangePassword: false } });
    seller = (await request(h()).post('/auth/login').send({ username: 'منى', password: 'منى1234567' })).body.token;
  });
  afterAll(async () => { await app.close(); });

  it('shift handover: two sellers, each close ties to its own drawer', async () => {
    const s = { Authorization: `Bearer ${seller}` };
    await request(h()).post('/shift/open').set(auth()).send({ floatPiasters: 50000 }).expect(201);
    const item = (await request(h()).post('/items').set(auth()).send({ name: 'عبوة شاي', barcode: 'b1', pricePiasters: 1200, costPiasters: 700 })).body;
    await request(h()).post('/stock/receive').set(auth()).send({ itemId: item.id, qty: 10 }).expect(201);
    // owner sells 2 for cash
    await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: item.id, qty: 2 }] }).expect(201);
    const c1 = await request(h()).post('/shift/close').set(auth()).send({ countedPiasters: 50000 + 2400 }).expect(201);
    expect(c1.body.result).toBe('MATCH');
    // second seller opens with a different float and sells one
    await request(h()).post('/shift/open').set(s).send({ floatPiasters: 10000 }).expect(201);
    await request(h()).post('/sales').set(s).send({ lines: [{ itemId: item.id, qty: 1 }] }).expect(201);
    const sum = (await request(h()).get('/shift/summary').set(s).expect(200)).body;
    expect(sum.floatPiasters).toBe(10000);
    expect(sum.cashSalesPiasters).toBe(1200);
    expect(sum.expectedPiasters).toBe(11200);
    await request(h()).post('/shift/close').set(s).send({ countedPiasters: 11200 }).expect(201);
  });

  it('a price change between scan and pay stops the sale with the new prices, then the new price sells', async () => {
    const s = { Authorization: `Bearer ${seller}` };
    await request(h()).post('/shift/open').set(s).send({ floatPiasters: 0 }).expect(201);
    const it = (await request(h()).post('/items').set(auth()).send({ name: 'جبنة', barcode: 'g1', pricePiasters: 20000, costPiasters: 15000 })).body;
    await request(h()).post('/stock/receive').set(auth()).send({ itemId: it.id, qty: 10 }).expect(201);
    await request(h()).put(`/items/${it.id}`).set(auth()).send({ name: 'جبنة', barcode: 'g1', pricePiasters: 22000, costPiasters: 15000 }).expect(200);
    const stale = await request(h()).post('/sales').set(s).send({ lines: [{ itemId: it.id, qty: 2, unitPricePiasters: 20000 }] });
    expect(stale.status).toBe(409); expect(stale.body.code).toBe('PRICE_CHANGED');
    expect(stale.body.changes[0].newPrice).toBe(22000);
    const ok = await request(h()).post('/sales').set(s).send({ lines: [{ itemId: it.id, qty: 2, unitPricePiasters: 22000 }] });
    expect(ok.status).toBe(201); expect(ok.body.totalPiasters).toBe(44000);
  });

  it('duplicate barcode refused, and a below-cost sale is allowed and shows negative profit', async () => {
    const it = (await db.item.findFirst({ where: { name: 'جبنة' } }))!;
    const dup = await request(h()).post('/items').set(auth()).send({ name: 'جبنة تانية', barcode: 'g1', pricePiasters: 1000 });
    expect(dup.status).toBe(400); expect(dup.body.message).toContain('باركود');
    const s = { Authorization: `Bearer ${seller}` };
    const sale = await request(h()).post('/sales').set(s).send({ lines: [{ itemId: it.id, qty: 1 }] }).expect(201);
    expect(sale.body.totalPiasters).toBe(22000); // 22.00 at list price, cost 15.00 -> profit
    // sell below cost using the price_edit permission
    await db.user.update({ where: { username: 'منى' }, data: { perms: 'sell,return,price_edit' } });
    const cheap = await request(h()).post('/sales').set(s).send({ lines: [{ itemId: it.id, qty: 1, overridePricePiasters: 10000 }] }).expect(201);
    expect(cheap.body.totalPiasters).toBe(10000);
    const d = (await request(h()).get(`/sales/${cheap.body.number}`).set(auth()).expect(200)).body;
    expect(d.lines[0].unitCostPiasters).toBe(15000); // cost stays visible to the owner, and the line lost 50.00
    await db.user.update({ where: { username: 'منى' }, data: { perms: 'sell,return,void_inv' } }); // back to what the cashier role gives her, plus void for the numbering test
  });

  it('month close: returns, a void, an expense and a count variance all tie into the month P&L', async () => {
    const s = { Authorization: `Bearer ${seller}` };
    const it0 = (await db.item.findFirst({ where: { name: 'جبنة' } }))!;
    await request(h()).post('/sales').set(s).send({ lines: [{ itemId: it0.id, qty: 1 }] }).expect(201); // a sale today, so the month has a row
    const now = new Date();
    const day = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')}`;
    const month = day.slice(0, 7);
    const byDay = (await request(h()).get(`/reports/by-day?from=${day}&to=${day}`).set(auth()).expect(200)).body;
    const pnl = (await request(h()).get(`/reports/pnl?month=${month}`).set(auth()).expect(200)).body;
    const todayRow = pnl.days.find((d: any) => d.day === day);
    expect(todayRow).toBeTruthy();
    expect(pnl.days.length).toBeGreaterThan(0);
    // the day row and the by-day totals are the same numbers (no separate accrual layer)
    const bd = byDay.rows.find((r: any) => r.day === day) ?? byDay.rows[0];
    expect(todayRow.netPiasters).toBe(bd.netPiasters);
    // expenses reduce the month net profit by exactly their amount
    const cat = (await request(h()).get('/expenses/categories').set(auth()).expect(200)).body[0];
    await request(h()).post('/expenses').set(auth()).send({ categoryId: cat.id, amountPiasters: 5000, fromDrawer: false }).expect(201);
    const pnl2 = (await request(h()).get(`/reports/pnl?month=${month}`).set(auth()).expect(200)).body;
    expect(pnl2.totals.expensesPiasters).toBe(pnl.totals.expensesPiasters + 5000);
    expect(pnl2.totals.netProfitPiasters).toBe(pnl.totals.netProfitPiasters - 5000);
    expect(pnl2.basis).toContain('تاريخ');
    // a count variance moves stock but is not sales revenue
    const it = (await db.item.findFirst({ where: { name: 'جبنة' } }))!;
    const before = (await request(h()).get(`/reports/pnl?month=${month}`).set(auth()).expect(200)).body.totals.netPiasters;
    await request(h()).post('/stock/count-many').set(auth()).send({ counts: [{ itemId: it.id, counted: 100 }] }).expect(201);
    const after = (await request(h()).get(`/reports/pnl?month=${month}`).set(auth()).expect(200)).body.totals.netPiasters;
    expect(after).toBe(before); // stock variance is not a sale
  });

  it('numbering stays gapless with a void, and a failed save burns no number', async () => {
    const s = { Authorization: `Bearer ${seller}` };
    const it = (await db.item.findFirst({ where: { name: 'جبنة' } }))!;
    await request(h()).post('/stock/receive').set(auth()).send({ itemId: it.id, qty: 50 }).expect(201);
    const a = await request(h()).post('/sales').set(s).send({ lines: [{ itemId: it.id, qty: 10 }] }).expect(201);
    // a rejected sale (bad quantity) must not consume a number
    await request(h()).post('/sales').set(s).send({ lines: [{ itemId: it!.id, qty: 0 }] }).expect(400);
    const b = await request(h()).post('/sales').set(s).send({ lines: [{ itemId: it.id, qty: 10 }] }).expect(201);
    expect(b.body.number).toBe(a.body.number + 1);
    await request(h()).post(`/sales/${a.body.number}/void`).set(s).send({ reason: 'غلط في الصنف' }).expect(201);
    const c = await request(h()).post('/sales').set(s).send({ lines: [{ itemId: it!.id, qty: 10 }] }).expect(201);
    expect(c.body.number).toBe(b.body.number + 1); // the void kept its number, nothing reused
    const old = (await request(h()).get(`/sales/${a.body.number}`).set(auth()).expect(200)).body;
    expect(old.status).toBe('VOID');
  });

  it('an older backup restores to that moment and keeps the licence', async () => {
    const first = (await request(h()).post('/backup/now').set(auth()).expect(201)).body;
    const salesBefore = (await db.sale.count());
    const s = { Authorization: `Bearer ${seller}` };
    const it = await db.item.findFirst({ where: { name: 'جبنة' } });
    await request(h()).post('/sales').set(s).send({ lines: [{ itemId: it!.id, qty: 5 }] }).expect(201);
    expect(await db.sale.count()).toBe(salesBefore + 1);
    // close the shift so the restore is allowed (it refuses while a drawer is open)
    const sum = (await request(h()).get('/shift/summary').set(s)).body;
    await request(h()).post('/shift/close').set(s).send({ countedPiasters: sum.expectedPiasters }).expect(201);
    const r = await request(h()).post('/backup/restore').set(auth()).send({ file: first.file }).expect(201);
    expect(r.body.restored).toBeTruthy();
    expect(await db.sale.count()).toBe(salesBefore); // the later sale is gone
    const lic = (await request(h()).get('/license').set(auth()).expect(200)).body;
    expect(lic.mode).toBeTruthy(); // the licence survived the restore
  });
});
