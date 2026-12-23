import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { PERM_LABEL, TICKABLE } from '../src/auth/permissions';

describe('purchases, void, item card, stocktake, arabic auth', () => {
  let app: INestApplication, db: PrismaService, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const h = () => app.getHttpServer();
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` })
      .send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
  });
  afterAll(async () => { await app.close(); });

  it('arabic username and password work at signup and login', async () => {
    const c = await request(h()).post('/users').set(auth()).send({ username: 'أحمد الكاشير', password: 'كلمةسر1234', fullName: 'أحمد', role: 'CASHIER' });
    expect(c.status).toBe(201); expect(c.body.username).toBe('أحمد الكاشير');
    await db.user.update({ where: { username: 'أحمد الكاشير' }, data: { mustChangePassword: false } });
    const l = await request(h()).post('/auth/login').send({ username: 'أحمد الكاشير', password: 'كلمةسر1234' });
    expect(l.status).toBe(201); expect(l.body.token).toBeTruthy();
  });

  it('purchase invoice: multiple items, stock up, weighted average cost, supplier account', async () => {
    const sup = (await request(h()).post('/parties').set(auth()).send({ name: 'مورد الشاي', kind: 'SUPPLIER' })).body;
    const tea = (await request(h()).post('/items').set(auth()).send({ name: 'شاي', barcode: 't1', pricePiasters: 1000, costPiasters: 500 })).body;
    await request(h()).post('/stock/receive').set(auth()).send({ itemId: tea.id, qty: 10 }).expect(201); // 10 @ 500
    const sugar = (await request(h()).post('/items').set(auth()).send({ name: 'سكر', pricePiasters: 500 })).body;
    const r = await request(h()).post('/purchases').set(auth()).send({ supplierId: sup.id, paidPiasters: 3000,
      lines: [{ itemId: tea.id, qty: 10, costPiasters: 800 }, { itemId: sugar.id, qty: 20, costPiasters: 300 }] });
    expect(r.status).toBe(201); expect(r.body.number).toBe(1);
    expect(r.body.totalPiasters).toBe(14000); expect(r.body.creditPiasters).toBe(11000);
    const t = (await db.item.findUnique({ where: { id: tea.id } }))!;
    expect(t.stock).toBe(20); expect(t.costPiasters).toBe(650); // (10*500 + 10*800) / 20
    expect((await db.item.findUnique({ where: { id: sugar.id } }))!.stock).toBe(20);
    const st = await request(h()).get(`/parties/${sup.id}`).set(auth());
    expect(st.body.remainingPiasters).toBe(11000);
  });

  it('purchase on account without a supplier is rejected with a fix', async () => {
    const sugar = (await db.item.findFirst({ where: { name: 'سكر' } }))!;
    const r = await request(h()).post('/purchases').set(auth()).send({ paidPiasters: 0, lines: [{ itemId: sugar.id, qty: 1, costPiasters: 300 }] });
    expect(r.status).toBe(400); expect(r.body.fix).toContain('المورد');
  });

  it('purchase return: stock down, supplier account down, returnable quantities tracked', async () => {
    const tea = (await db.item.findFirst({ where: { name: 'شاي' } }))!;
    const inv = await request(h()).get('/purchases/1').set(auth());
    const line = inv.body.lines.find((l: any) => l.itemId === tea.id);
    const r = await request(h()).post('/purchases/1/return').set(auth()).send({ reason: 'تالف', lines: [{ purchaseLineId: line.id, qty: 4 }] });
    expect(r.status).toBe(201); expect(r.body.refundPiasters).toBe(3200);
    expect((await db.item.findUnique({ where: { id: tea.id } }))!.stock).toBe(16);
    const sup = (await db.party.findFirst({ where: { kind: 'SUPPLIER' } }))!;
    const st = await request(h()).get(`/parties/${sup.id}`).set(auth());
    expect(st.body.remainingPiasters).toBe(11000 - 3200);
    const again = await request(h()).post('/purchases/1/return').set(auth()).send({ lines: [{ purchaseLineId: line.id, qty: 7 }] });
    expect(again.status).toBe(400); expect(again.body.what).toContain('المتبقي');
  });

  it('void purchase: only before any return, stock and account reversed', async () => {
    const v = await request(h()).post('/purchases/1/void').set(auth()).send({ reason: 'غلط' });
    expect(v.status).toBe(400); expect(v.body.fix).toContain('مرتجع');
    const sugar = (await db.item.findFirst({ where: { name: 'سكر' } }))!;
    const p = await request(h()).post('/purchases').set(auth()).send({ paySource: 'OUTSIDE', lines: [{ itemId: sugar.id, qty: 5, costPiasters: 300 }] });
    expect(p.status).toBe(201);
    const v2 = await request(h()).post('/purchases/2/void').set(auth()).send({ reason: 'اتسجلت غلط' });
    expect(v2.status).toBe(201); expect(v2.body.status).toBe('VOID');
    expect((await db.item.findUnique({ where: { id: sugar.id } }))!.stock).toBe(20);
    const v3 = await request(h()).post('/purchases/2/void').set(auth()).send({ reason: 'تاني' });
    expect(v3.status).toBe(400);
  });

  it('sale void: stock back, money out of the drawer, out of reports, credit cancelled', async () => {
    const tea = (await db.item.findFirst({ where: { name: 'شاي' } }))!;
    await request(h()).post('/shift/open').set(auth()).send({ floatPiasters: 1000 }).expect(201);
    const s = await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: tea.id, qty: 2 }], cashPiasters: 2000 });
    expect(s.status).toBe(201);
    expect((await db.item.findUnique({ where: { id: tea.id } }))!.stock).toBe(14);
    const noReason = await request(h()).post('/sales/1/void').set(auth()).send({});
    expect(noReason.status).toBe(400); expect(noReason.body.fix).toContain('سبب');
    const v = await request(h()).post('/sales/1/void').set(auth()).send({ reason: 'الزبون غيّر رأيه' });
    expect(v.status).toBe(201); expect(v.body.status).toBe('VOID');
    expect((await db.item.findUnique({ where: { id: tea.id } }))!.stock).toBe(16);
    // money came in and left again: the drawer expectation is just the float
    const c = await request(h()).get('/shift/summary').set(auth());
    expect(c.body.expectedPiasters).toBe(1000);
    // voided sale is out of the profit report
    const rep = await request(h()).get('/reports/by-day').set(auth());
    expect(rep.body.totals.grossPiasters).toBe(0);
    // and cannot be returned or voided again
    expect((await request(h()).post('/sales/1/return').set(auth()).send({ reason: 'x' })).status).toBe(400);
    expect((await request(h()).post('/sales/1/void').set(auth()).send({ reason: 'x' })).status).toBe(400);
    await request(h()).post('/shift/close').set(auth()).send({ countedPiasters: 1000 }).expect(201);
  });

  it('sales search by number, item and date range', async () => {
    const tea = (await db.item.findFirst({ where: { name: 'شاي' } }))!;
    await request(h()).post('/shift/open').set(auth()).send({ floatPiasters: 0 });
    await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: tea.id, qty: 1 }] }).expect(201);
    const byNum = await request(h()).get('/sales?number=0000000002').set(auth());
    expect(byNum.body.length).toBe(1); expect(byNum.body[0].number).toBe(2);
    const byItem = await request(h()).get(`/sales?itemId=${tea.id}`).set(auth());
    expect(byItem.body.some((x: any) => x.number === 2)).toBe(true);
    const today = new Date(); const d = `${today.getFullYear()}-${String(today.getMonth() + 1).padStart(2, '0')}-${String(today.getDate()).padStart(2, '0')}`;
    const byDate = await request(h()).get(`/sales?from=${d}&to=${d}`).set(auth());
    expect(byDate.body.length).toBeGreaterThan(0);
    const none = await request(h()).get('/sales?number=999').set(auth());
    expect(none.body.length).toBe(0);
    const byAmount = await request(h()).get('/sales?amount=10').set(auth()); // tea sells at 10.00
    expect(byAmount.body.some((x: any) => x.number === 2)).toBe(true);
    const byCustomer = await request(h()).get('/sales?customer=' + encodeURIComponent('محمد')).set(auth());
    expect(byCustomer.body.length).toBe(0);
    await request(h()).post('/shift/close').set(auth()).send({ countedPiasters: 1000 }).expect(201);
  });

  it('item card: movements with running balance and totals', async () => {
    const tea = (await db.item.findFirst({ where: { name: 'شاي' } }))!;
    const r = await request(h()).get(`/items/${tea.id}/card`).set(auth());
    expect(r.status).toBe(200);
    expect(r.body.item.name).toBe('شاي');
    expect(r.body.moves.length).toBeGreaterThan(0);
    expect(r.body.moves[0].balance).toBe(15);
    expect(r.body.totals.soldQty).toBe(1); expect(r.body.totals.purchasedQty).toBe(10); // the voided sale's lines are excluded
    expect(r.body.salesLines.length).toBe(1);
    expect(r.body.salesLines[0].saleNumber).toBe(2);
    expect(r.body.salesLines[0].seller).toBe('صاحب المحل');
    expect(typeof r.body.item.costPiasters).toBe('number'); // the owner may see cost
    const purMove = r.body.moves.find((m: any) => m.type === 'PURCHASE');
    expect(purMove.party).toBe('مورد الشاي'); // اسم المورد جاي مع حركة الشراء عشان البحث بالاسم
    expect(typeof r.body.salesLines[0].customer).toBe('string');
  });

  it('item card: the customer name comes with the sale row, so the card can be searched by name', async () => {
    const tea = (await db.item.findFirst({ where: { name: 'شاي' } }))!;
    const cust = (await request(h()).post('/parties').set(auth()).send({ name: 'أستاذة سامية', kind: 'CUSTOMER' })).body;
    // بنربط عميل بفاتورة مدفوعة موجودة (بدون ما نغيّر مخزون ولا أرصدة) ونتأكد إن اسمه جاي مع سطر البيع
    const sale2 = (await db.sale.findFirst({ where: { number: 2 } }))!;
    await db.sale.update({ where: { id: sale2.id }, data: { partyId: cust.id } });
    const card = await request(h()).get(`/items/${tea.id}/card`).set(auth());
    const row = card.body.salesLines.find((l: any) => l.saleNumber === 2);
    expect(row.customer).toBe('أستاذة سامية');
    expect(row.seller).toBeTruthy();
  });

  it('cost is not sent to a user without the cost permission, in the card or in the stocktake answer', async () => {
    // a user with stock_manage ticked and cost left off: the screen hides cost, and so must the server
    const c = await request(h()).post('/users').set(auth())
      .send({ username: 'امين المخزن', password: 'كلمةسر1234', fullName: 'أمين', role: 'CASHIER', perms: ['stock_manage', 'stock_count'] });
    expect(c.status).toBe(201);
    await db.user.update({ where: { username: 'امين المخزن' }, data: { mustChangePassword: false } });
    const l = await request(h()).post('/auth/login').send({ username: 'امين المخزن', password: 'كلمةسر1234' });
    const storeAuth = { Authorization: `Bearer ${l.body.token}` };
    const tea = (await db.item.findFirst({ where: { name: 'شاي' } }))!;
    const card = await request(h()).get(`/items/${tea.id}/card`).set(storeAuth);
    expect(card.status).toBe(200);
    expect(card.body.item.costPiasters).toBeUndefined();
    expect(card.body.totals.profitPiasters).toBeUndefined();
    // counted at the shelf's own quantity, so the stocktake changes nothing for the tests after it
    const count = await request(h()).post('/stock/count-many').set(storeAuth).send({ counts: [{ itemId: tea.id, counted: tea.stock }] });
    expect(count.status).toBe(201);
    expect(count.body.summary.valuePiasters).toBeUndefined();
    expect(count.body.rows[0].valuePiasters).toBeUndefined();
    expect(count.body.rows[0].diff).toBe(0);

    // the refusal names the permission the user is missing, and that permission exists in the catalogue
    const cashier = await request(h()).post('/auth/login').send({ username: 'أحمد الكاشير', password: 'كلمةسر1234' });
    const refused = await request(h()).post('/stock/receive').set({ Authorization: `Bearer ${cashier.body.token}` }).send({ itemId: tea.id, qty: 1 });
    expect(refused.status).toBe(403);
    expect(refused.body.message).toContain(PERM_LABEL.stock_receive);
    expect(refused.body.message).toContain('مالكش صلاحية');
    expect(refused.body.message).not.toMatch(/undefined/);
    for (const p of TICKABLE) expect(PERM_LABEL[p] ?? '').not.toBe('');
  });

  it('stocktake count-many: per-item differences and summary', async () => {
    const tea = (await db.item.findFirst({ where: { name: 'شاي' } }))!;
    const sugar = (await db.item.findFirst({ where: { name: 'سكر' } }))!;
    const r = await request(h()).post('/stock/count-many').set(auth()).send({ counts: [{ itemId: tea.id, counted: 14 }, { itemId: sugar.id, counted: 21 }] });
    expect(r.status).toBe(201);
    expect(r.body.summary).toMatchObject({ counted: 2, changed: 2, plus: 1, minus: 1 });
    expect(typeof r.body.summary.valuePiasters).toBe('number'); // the value of the differences, for whoever may see cost
    expect((await db.item.findUnique({ where: { id: tea.id } }))!.stock).toBe(14);
  });

  it('shelf field: saved, listed, filtered', async () => {
    const it = (await request(h()).post('/items').set(auth()).send({ name: 'مكرونة', pricePiasters: 700, shelf: 'رف 3' })).body;
    expect(it.shelf).toBe('رف 3');
    const shelves = await request(h()).get('/items/shelves').set(auth());
    expect(shelves.body).toContain('رف 3');
    const filtered = await request(h()).get('/items?shelf=' + encodeURIComponent('رف 3')).set(auth());
    expect(filtered.body.some((x: any) => x.id === it.id)).toBe(true);
  });

  it('item delete: unused deletes, used is refused with the deactivate fix', async () => {
    const tmp = (await request(h()).post('/items').set(auth()).send({ name: 'مؤقت', pricePiasters: 100 })).body;
    expect((await request(h()).delete(`/items/${tmp.id}`).set(auth())).status).toBe(200);
    const tea = (await db.item.findFirst({ where: { name: 'شاي' } }))!;
    const used = await request(h()).delete(`/items/${tea.id}`).set(auth());
    expect(used.status).toBe(400); expect(used.body.fix).toContain('وقّفه');
  });

  it('dead stock and account balances reports', async () => {
    const dead = await request(h()).get('/reports/dead-stock').set(auth());
    expect(dead.status).toBe(200);
    expect(dead.body.rows.some((r: any) => r.name === 'مكرونة')).toBe(true); // never sold
    expect(dead.body.rows.some((r: any) => r.name === 'شاي')).toBe(false);
    const bal = await request(h()).get('/parties/balances').set(auth());
    expect(bal.status).toBe(200);
    expect(bal.body.payablesPiasters).toBe(7800); // 11000 bought on account - 3200 returned
    expect(bal.body.rows[0].name).toBe('مورد الشاي');
  });

  it('monthly pnl ties to the by-day report and breaks expenses by category', async () => {
    const cats = (await request(h()).get('/expenses/categories').set(auth())).body;
    const rent = cats.find((c: any) => c.name === 'إيجار');
    await request(h()).post('/expenses').set(auth()).send({ categoryId: rent.id, amountPiasters: 5000, note: 'إيجار الشهر' }).expect(201);
    const now = new Date(), month = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}`;
    const last = new Date(now.getFullYear(), now.getMonth() + 1, 0);
    const lastDay = `${month}-${String(last.getDate()).padStart(2, '0')}`;
    const p = (await request(h()).get(`/reports/pnl?month=${month}`).set(auth()).expect(200)).body;
    const t = p.totals;
    expect(t.netPiasters).toBe(t.grossPiasters - t.returnsPiasters);
    expect(t.cogsPiasters).toBe(t.netPiasters - t.grossProfitPiasters);
    expect(t.netProfitPiasters).toBe(t.grossProfitPiasters - t.expensesPiasters);
    expect(p.expensesByCategory.reduce((a: number, c: any) => a + c.totalPiasters, 0)).toBe(t.expensesPiasters);
    expect(p.expensesByCategory.some((c: any) => c.category === 'إيجار' && c.totalPiasters >= 5000)).toBe(true);
    expect(p.days.reduce((a: number, d: any) => a + d.grossPiasters, 0)).toBe(t.grossPiasters);
    // the by-day report over the same month must give the same totals
    const bd = (await request(h()).get(`/reports/by-day?from=${month}-01&to=${lastDay}`).set(auth()).expect(200)).body.totals;
    expect(bd.netPiasters).toBe(t.netPiasters);
    expect(bd.profitPiasters).toBe(t.grossProfitPiasters);
    expect(bd.expensesPiasters).toBe(t.expensesPiasters);
    expect(bd.profitAfterExpensesPiasters).toBe(t.netProfitPiasters);
    const bad = await request(h()).get('/reports/pnl?month=2026-13').set(auth());
    expect(bad.status).toBe(400);
  });

  it('price override needs price_edit, records list price and editor, profit uses the new price', async () => {
    const cash = await request(h()).post('/auth/login').send({ username: 'أحمد الكاشير', password: 'كلمةسر1234' });
    const t = { Authorization: `Bearer ${cash.body.token}` };
    const tea = (await db.item.findFirst({ where: { name: 'شاي' } }))!;
    await request(h()).post('/shift/open').set(t).send({ floatPiasters: 0 });
    // without the permission: refused with a fix
    const no = await request(h()).post('/sales').set(t).send({ lines: [{ itemId: tea.id, qty: 1, overridePricePiasters: 700 }] });
    expect(no.status).toBe(403); expect(no.body.fix).toContain('المدير');
    // grant the tick and try again
    await db.user.update({ where: { username: 'أحمد الكاشير' }, data: { perms: 'sell,return,price_edit' } });
    const yes = await request(h()).post('/sales').set(t).send({ lines: [{ itemId: tea.id, qty: 2, overridePricePiasters: 700 }] });
    expect(yes.status).toBe(201);
    const d = (await request(h()).get(`/sales/${yes.body.number}`).set(auth()).expect(200)).body;
    expect(d.lines[0].unitPricePiasters).toBe(700);
    expect(d.lines[0].listPricePiasters).toBe(tea.pricePiasters);
    expect(d.lines[0].priceEditedBy).toBe('أحمد');
    // a sale at list price carries no edit marker
    const plain = await request(h()).post('/sales').set(t).send({ lines: [{ itemId: tea.id, qty: 1 }] });
    const d2 = (await request(h()).get(`/sales/${plain.body.number}`).set(auth()).expect(200)).body;
    expect(d2.lines[0].listPricePiasters).toBeNull();
    expect(d2.lines[0].priceEditedBy).toBeNull();
  });

  it('purchase return takes units out at their line cost and recalculates the average', async () => {
    const oil = (await request(h()).post('/items').set(auth()).send({ name: 'زيت', pricePiasters: 1000, costPiasters: 400 })).body;
    await request(h()).post('/stock/receive').set(auth()).send({ itemId: oil.id, qty: 10 }).expect(201); // 10 @ 400
    const p = await request(h()).post('/purchases').set(auth()).send({ paySource: 'OUTSIDE', lines: [{ itemId: oil.id, qty: 10, costPiasters: 700 }] }).expect(201); // 20 @ 550
    let it = (await db.item.findUnique({ where: { id: oil.id } }))!;
    expect(it.costPiasters).toBe(550);
    const full = await db.purchase.findFirst({ where: { number: p.body.number }, include: { lines: true } });
    // return 5 of the 700-cost units: value 20*550 - 5*700 = 7500 over 15 -> 500
    const lineId = full!.lines[0].id;
    await request(h()).post(`/purchases/${p.body.number}/return`).set(auth()).send({ reason: 'تالف', lines: [{ purchaseLineId: lineId, qty: 5 }] }).expect(201);
    it = (await db.item.findUnique({ where: { id: oil.id } }))!;
    expect(it.stock).toBe(15); expect(it.costPiasters).toBe(500);
    // voiding an invoice whose goods were sold is refused and points to a purchase return
    const t = { Authorization: `Bearer ${(await request(h()).post('/auth/login').send({ username: 'أحمد الكاشير', password: 'كلمةسر1234' })).body.token}` };
    const p2 = await request(h()).post('/purchases').set(auth()).send({ paySource: 'OUTSIDE', lines: [{ itemId: oil.id, qty: 5, costPiasters: 500 }] }).expect(201);
    await request(h()).post('/sales').set(t).send({ lines: [{ itemId: oil.id, qty: 16 }] }).expect(201); // 20 - 16 = 4 left
    const v = await request(h()).post(`/purchases/${p2.body.number}/void`).set(auth()).send({ reason: 'غلط' });
    expect(v.status).toBe(400); expect(v.body.fix).toContain('مرتجع شراء');
  });

  it('reorder alerts: open on reaching the minimum, close by purchase or reasoned dismissal', async () => {
    const t = { Authorization: `Bearer ${(await request(h()).post('/auth/login').send({ username: 'أحمد الكاشير', password: 'كلمةسر1234' })).body.token}` };
    await db.user.update({ where: { username: 'أحمد الكاشير' }, data: { perms: 'sell,return,price_edit' } }); // no purchase perm
    const beans = (await request(h()).post('/items').set(auth()).send({ name: 'فول', pricePiasters: 300, costPiasters: 100, minStock: 5 })).body;
    await request(h()).post('/stock/receive').set(auth()).send({ itemId: beans.id, qty: 6 }).expect(201);
    expect((await request(h()).get('/alerts').set(t)).status).toBe(403); // cashier has no purchase perm
    expect((await request(h()).get('/alerts').set(auth())).body.count).toBe(0);
    // sell 2 pieces as the cashier: 6 - 2 = 4 <= 5, alert opens
    await request(h()).post('/sales').set(t).send({ lines: [{ itemId: beans.id, qty: 2 }] }).expect(201);
    const open1 = (await request(h()).get('/alerts').set(auth())).body;
    expect(open1.count).toBe(1);
    expect(open1.rows[0].item.name).toBe('فول');
    expect(open1.rows[0].stock).toBe(4);
    expect(open1.rows[0].suggestedQty).toBe(6); // refill to twice the minimum (2*5 - 4)
    // another sale does not duplicate the alert
    await request(h()).post('/sales').set(t).send({ lines: [{ itemId: beans.id, qty: 1 }] }).expect(201);
    expect((await request(h()).get('/alerts').set(auth())).body.count).toBe(1);
    // dismiss needs a reason; with one it records who and when
    expect((await request(h()).post(`/alerts/${open1.rows[0].id}/dismiss`).set(auth()).send({ reason: '' })).status).toBe(400);
    await request(h()).post(`/alerts/${open1.rows[0].id}/dismiss`).set(auth()).send({ reason: 'الصنف هيتوقف' }).expect(201);
    const hist = (await request(h()).get('/alerts/history').set(auth())).body;
    expect(hist[0].how).toBe('DISMISSED'); expect(hist[0].dismissedBy).toBe('صاحب المحل'); expect(hist[0].dismissReason).toBe('الصنف هيتوقف');
    // goes low again, then a purchase closes it with the purchase number
    await request(h()).post('/sales').set(t).send({ lines: [{ itemId: beans.id, qty: 2 }] }).expect(201); // stock 1
    const open2 = (await request(h()).get('/alerts').set(auth())).body;
    expect(open2.count).toBe(1);
    await request(h()).post('/purchases').set(auth()).send({ paySource: 'OUTSIDE', lines: [{ itemId: beans.id, qty: 10, costPiasters: 100 }] }).expect(201);
    expect((await request(h()).get('/alerts').set(auth())).body.count).toBe(0);
    const hist2 = (await request(h()).get('/alerts/history').set(auth())).body;
    expect(hist2[0].how).toBe('PURCHASE'); expect(hist2[0].purchaseNumber).toBeTruthy();
  });

  it('drawer purchase: the drawer drops, the close shows it, voiding reverses it, void after close refused', async () => {
    const rice = (await request(h()).post('/items').set(auth()).send({ name: 'أرز', pricePiasters: 200, costPiasters: 100 })).body;
    await request(h()).post('/shift/open').set(auth()).send({ floatPiasters: 10000 }).expect(201);
    const before = (await request(h()).get('/shift/summary').set(auth()).expect(200)).body;
    const p = await request(h()).post('/purchases').set(auth()).send({ paySource: 'DRAWER', lines: [{ itemId: rice.id, qty: 5, costPiasters: 100 }] }).expect(201);
    expect(p.body.paySource).toBe('DRAWER');
    const mid = (await request(h()).get('/shift/summary').set(auth()).expect(200)).body;
    expect(mid.drawerPurchasesPiasters).toBe(500);
    expect(mid.expectedPiasters).toBe(before.expectedPiasters - 500);
    // credit source forces zero paid, and paid with credit source is refused
    const bad = await request(h()).post('/purchases').set(auth()).send({ paySource: 'CREDIT', paidPiasters: 100, lines: [{ itemId: rice.id, qty: 1, costPiasters: 100 }] });
    expect(bad.status).toBe(400);
    // void while the shift is open: the drawer is whole again
    await request(h()).post(`/purchases/${p.body.number}/void`).set(auth()).send({ reason: 'غلط' }).expect(201);
    const after = (await request(h()).get('/shift/summary').set(auth()).expect(200)).body;
    expect(after.drawerPurchasesPiasters).toBe(0);
    expect(after.expectedPiasters).toBe(before.expectedPiasters);
    // a fresh drawer purchase, then close: void is refused afterwards
    const p2 = await request(h()).post('/purchases').set(auth()).send({ paySource: 'DRAWER', lines: [{ itemId: rice.id, qty: 2, costPiasters: 100 }] }).expect(201);
    const close = await request(h()).post('/shift/close').set(auth()).send({ countedPiasters: after.expectedPiasters - 200 });
    expect(close.status).toBe(201);
    const v = await request(h()).post(`/purchases/${p2.body.number}/void`).set(auth()).send({ reason: 'غلط' });
    expect(v.status).toBe(400); expect(v.body.fix).toContain('مرتجع شراء');
  });

  it('cashier cannot purchase or void', async () => {
    const cash = await request(h()).post('/auth/login').send({ username: 'أحمد الكاشير', password: 'كلمةسر1234' });
    const t = { Authorization: `Bearer ${cash.body.token}` };
    const tea = (await db.item.findFirst({ where: { name: 'شاي' } }))!;
    expect((await request(h()).post('/purchases').set(t).send({ lines: [{ itemId: tea.id, qty: 1, costPiasters: 1 }] })).status).toBe(403);
    expect((await request(h()).post('/sales/1/void').set(t).send({ reason: 'x' })).status).toBe(403);
    expect((await request(h()).get('/sales').set(t)).status).toBe(403);
  });
});
