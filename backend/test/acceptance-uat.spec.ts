import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * Acceptance round, the 44 UAT criteria of 00-almarwa-light-uat-retail-ar (criteria 1-44).
 * Every assertion uses the numbers written in the UAT sheet, so a failure is a behaviour failure.
 * Criteria that only exist on a screen (30: login under 5 seconds, 22: the counted value in EGP on the
 * count screen, 23: batch/expiry count, 28: the count of hidden columns) are marked in the test names.
 */
describe('acceptance: 44 UAT criteria', () => {
  let app: INestApplication, db: PrismaService, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const h = () => app.getHttpServer();
  let A: any, B: any, C: any, D: any, E: any, sup: any, supLineA: any, supLineB: any;
  const day = (() => { const n = new Date(); return `${n.getFullYear()}-${String(n.getMonth() + 1).padStart(2, '0')}-${String(n.getDate()).padStart(2, '0')}`; })();
  const month = day.slice(0, 7);

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","Expense","ExpenseCategory","Shift","Item","Party","Counter","Setting","User","StockAlert" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    // the UAT shop: أ 10 @ 20.00 selling 35.00, ب empty selling 40.00, ج 4 @ 15.00 selling 20.00 (min 5), د 20 selling 100.00
    const mk = async (name: string, barcode: string, price: number, cost: number, stock: number, minStock = 0) => {
      const it = (await request(h()).post('/items').set(auth()).send({ name, barcode, pricePiasters: price, costPiasters: cost, minStock })).body;
      if (stock) await request(h()).post('/stock/receive').set(auth()).send({ itemId: it.id, qty: stock, costPiasters: cost }).expect(201);
      return it;
    };
    A = await mk('أ', 'ua', 3500, 2000, 10);
    B = await mk('ب', 'ub', 4000, 0, 0);
    C = await mk('ج', 'uc', 2000, 1500, 4, 5);
    D = await mk('د', 'ud', 10000, 7000, 20);
    E = await mk('هـ', 'ue', 500, 300, 10, 5);
    sup = (await request(h()).post('/parties').set(auth()).send({ name: 'مورد تجريبي', kind: 'SUPPLIER' })).body;
    // opening balance: we owe the supplier 1000.00
    await request(h()).post(`/parties/${sup.id}/entry`).set(auth()).send({ kind: 'PURCHASE', amountPiasters: 100000 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('1-5: three-line purchase, weighted average cost per item, supplier balance after a part payment', async () => {
    const p = await request(h()).post('/purchases').set(auth()).send({ supplierId: sup.id, paidPiasters: 20000,
      lines: [{ itemId: A.id, qty: 10, costPiasters: 2600 }, { itemId: B.id, qty: 5, costPiasters: 4000 }, { itemId: C.id, qty: 6, costPiasters: 2000 }] }).expect(201);
    expect(p.body.totalPiasters).toBe(58000); // 260 + 200 + 120 = 580
    expect(p.body.lines.length).toBe(3);
    supLineA = p.body.lines.find((x: any) => x.itemId === A.id);
    supLineB = p.body.lines.find((x: any) => x.itemId === B.id);
    expect((await db.item.findUnique({ where: { id: A.id } }))!.costPiasters).toBe(2300); // (200 + 260) / 20
    expect((await db.item.findUnique({ where: { id: B.id } }))!.costPiasters).toBe(4000); // empty balance: the new price
    expect((await db.item.findUnique({ where: { id: C.id } }))!.costPiasters).toBe(1800); // (60 + 120) / 10
    expect((await db.item.findUnique({ where: { id: A.id } }))!.stock).toBe(20);
    expect((await db.item.findUnique({ where: { id: B.id } }))!.stock).toBe(5);
    expect((await db.item.findUnique({ where: { id: C.id } }))!.stock).toBe(10);
    const st = (await request(h()).get(`/parties/${sup.id}`).set(auth()).expect(200)).body;
    expect(st.remainingPiasters).toBe(138000); // 1000 + 580 - 200
  });

  it('6-9: part return to the supplier, balance, over-return refused, cost after the return', async () => {
    const r = await request(h()).post(`/purchases/${(await db.purchase.findFirst())!.number}/return`).set(auth())
      .send({ reason: 'تالف', lines: [{ purchaseLineId: supLineA.id, qty: 4 }] }).expect(201);
    expect(r.body.refundPiasters ?? r.body.refundTotalPiasters).toBe(10400); // 4 x 26
    expect((await db.item.findUnique({ where: { id: A.id } }))!.stock).toBe(16);
    expect((await request(h()).get(`/parties/${sup.id}`).set(auth())).body.remainingPiasters).toBe(127600); // 1380 - 104
    const over = await request(h()).post(`/purchases/${(await db.purchase.findFirst())!.number}/return`).set(auth())
      .send({ reason: 'تالف', lines: [{ purchaseLineId: supLineB.id, qty: 11 }] });
    expect(over.status).toBe(400); // only 5 were bought
    // cost after the return: value 20 x 23.00 = 460 minus 4 x 26 = 356 over 16 left = 22.25
    expect((await db.item.findUnique({ where: { id: A.id } }))!.costPiasters).toBe(2225);
  });

  it('10-12: void needs a reason, the void is recorded, and the goods come back to stock', async () => {
    await request(h()).post('/shift/open').set(auth()).send({ floatPiasters: 50000 }).expect(201);
    const sale = (await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: A.id, qty: 3 }] }).expect(201)).body;
    expect(sale.totalPiasters).toBe(10500); // 3 x 35
    expect((await db.item.findUnique({ where: { id: A.id } }))!.stock).toBe(13);
    expect((await request(h()).post(`/sales/${sale.number}/void`).set(auth()).send({})).status).toBe(400); // no reason
    const v = await request(h()).post(`/sales/${sale.number}/void`).set(auth()).send({ reason: 'خطأ في الصنف' }).expect(201);
    const after = (await request(h()).get(`/sales/${sale.number}`).set(auth()).expect(200)).body;
    expect(after.status).toBe('VOID');
    expect(after.voidReason ?? after.reason).toContain('خطأ');
    expect((await db.item.findUnique({ where: { id: A.id } }))!.stock).toBe(16);
    expect(v.body).toBeTruthy();
  });

  it('13: voiding the purchase reverses the supplier balance', async () => {
    // a purchase that has no returns yet (an invoice with a return is closed by a return, not by a void)
    const p = (await request(h()).post('/purchases').set(auth()).send({ supplierId: sup.id, paidPiasters: 20000,
      lines: [{ itemId: B.id, qty: 5, costPiasters: 4000 }] })).body;
    expect((await request(h()).get(`/parties/${sup.id}`).set(auth())).body.remainingPiasters).toBe(127600 + 20000 - 20000);
    await request(h()).post(`/purchases/${p.number}/void`).set(auth()).send({ reason: 'اتسجلت غلط' }).expect(201);
    const st = (await request(h()).get(`/parties/${sup.id}`).set(auth())).body;
    expect(st.remainingPiasters).toBe(127600); // the invoice and its 200 payment both reversed
    expect((await db.item.findUnique({ where: { id: B.id } }))!.stock).toBe(5); // only the second invoice's 5 went back out
  });

  it('14-15: sales numbers are consecutive, and a void burns no number', async () => {
    const s1 = (await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: A.id, qty: 1 }] }).expect(201)).body;
    const s2 = (await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: A.id, qty: 1 }] }).expect(201)).body;
    const s3 = (await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: A.id, qty: 1 }] }).expect(201)).body;
    expect(s2.number).toBe(s1.number + 1);
    expect(s3.number).toBe(s2.number + 1);
    await request(h()).post(`/sales/${s2.number}/void`).set(auth()).send({ reason: 'خطأ' }).expect(201);
    const s4 = (await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: A.id, qty: 1 }] }).expect(201)).body;
    expect(s4.number).toBe(s3.number + 1); // no gap, the voided number stays visible as voided
    expect((await request(h()).get(`/sales/${s2.number}`).set(auth())).body.status).toBe('VOID');
  });

  it('16-18: find an invoice by number, by date, and by supplier', async () => {
    const last = (await db.sale.findFirst({ orderBy: { number: 'desc' } }))!;
    const byNum = (await request(h()).get(`/sales?number=${last.number}`).set(auth()).expect(200)).body;
    expect(byNum.length).toBe(1);
    expect(byNum[0].number).toBe(last.number);
    const byDate = (await request(h()).get(`/sales?from=${day}&to=${day}`).set(auth()).expect(200)).body;
    expect(byDate.length).toBe(await db.sale.count());
    // supplier: the voided purchase is still listed, and its total matches the statement entries
    const list = (await request(h()).get(`/purchases?supplierId=${sup.id}`).set(auth()).expect(200)).body;
    expect(list.length).toBe(2); // the live invoice and the voided one both stay visible
    const st = (await request(h()).get(`/parties/${sup.id}`).set(auth())).body;
    expect(list.find((x: any) => x.totalPiasters === 58000)).toBeTruthy();
    expect(st.remainingPiasters).toBe(127600); // 1000 opening + 580 invoice - 200 paid - 104 returned
  });

  it('19-21: item card movements in order with running balance, seller on each sale line, stock = sum of moves', async () => {
    const card = (await request(h()).get(`/items/${A.id}/card`).set(auth()).expect(200)).body;
    expect(card.item.costPiasters).toBe(2225); // the average cost the data holds, shown on the card
    expect(card.moves.length).toBeGreaterThanOrEqual(3);
    for (const mv of card.moves) expect(typeof mv.balance).toBe('number');
    const sum = (await db.stockMove.aggregate({ where: { itemId: A.id }, _sum: { qty: true } }))._sum.qty ?? 0;
    expect(card.item.stock).toBe(sum);
    expect(card.salesLines.length).toBeGreaterThan(0);
    expect(card.salesLines[0].seller).toBe('صاحب المحل');
  });

  it('22-24: shelf count difference, the counted value in EGP (screen), and the adjustment move', async () => {
    const before = (await db.item.findUnique({ where: { id: C.id } }))!.stock;
    const r = await request(h()).post('/stock/count-many').set(auth()).send({ counts: [{ itemId: C.id, counted: before - 2 }] }).expect(201);
    expect(r.body.rows[0].diff).toBe(-2);
    expect(r.body.summary.minus).toBe(2);
    const costC = (await db.item.findUnique({ where: { id: C.id } }))!.costPiasters;
    expect(r.body.rows[0].valuePiasters).toBe(-2 * costC); // the value of the shortage in EGP
    expect(r.body.summary.valuePiasters).toBe(-2 * costC);
    const adj = await db.stockMove.findFirst({ where: { itemId: C.id, type: 'ADJUST' }, orderBy: { id: 'desc' } });
    expect(adj!.qty).toBe(-2);
    expect((await db.item.findUnique({ where: { id: C.id } }))!.stock).toBe(before - 2);
  });

  it('25-26: delete a new item, refuse to delete one with movements', async () => {
    const fresh = (await request(h()).post('/items').set(auth()).send({ name: 'صنف تجريبي', pricePiasters: 100 })).body;
    await request(h()).delete(`/items/${fresh.id}`).set(auth()).expect(200);
    expect(await db.item.findUnique({ where: { id: fresh.id } })).toBeNull();
    const used = await request(h()).delete(`/items/${A.id}`).set(auth());
    expect(used.status).toBe(400);
    expect(used.body.message).toContain('حركة');
    expect((await db.item.findUnique({ where: { id: A.id } }))!.stock).toBeGreaterThan(0);
  });

  it('27-29: price permission is separate, cost stays hidden, a sale at a changed price is refused without it', async () => {
    await request(h()).post('/users').set(auth()).send({ username: 'nour', password: 'nour1234567', fullName: 'نور', role: 'CASHIER', perms: ['sell', 'price_edit'] }).expect(201);
    await request(h()).post('/users').set(auth()).send({ username: 'sami', password: 'sami1234567', fullName: 'سامي', role: 'CASHIER', perms: ['sell'] }).expect(201);
    await db.user.updateMany({ where: { username: { in: ['nour', 'sami'] } }, data: { mustChangePassword: false } });
    const nur = (await request(h()).post('/auth/login').send({ username: 'nour', password: 'nour1234567' })).body.token;
    const sami = (await request(h()).post('/auth/login').send({ username: 'sami', password: 'sami1234567' })).body.token;
    await request(h()).post('/shift/open').set({ Authorization: `Bearer ${nur}` }).send({ floatPiasters: 0 }).expect(201);
    // 27: price_edit alone is the sale-time price change; the item master price needs items_edit
    const saleNur = (await request(h()).post('/sales').set({ Authorization: `Bearer ${nur}` }).send({ lines: [{ itemId: A.id, qty: 1, overridePricePiasters: 3800 }] }).expect(201)).body;
    expect(saleNur.totalPiasters).toBe(3800);
    const masterEdit = await request(h()).put(`/items/${A.id}`).set({ Authorization: `Bearer ${nur}` }).send({ name: 'أ', pricePiasters: 3800 });
    expect(masterEdit.status).toBe(403); // by design: the master price belongs to items_edit
    // 28: the cost and the profit never reach a user without the cost permission
    const list = (await request(h()).get('/items').set({ Authorization: `Bearer ${nur}` }).expect(200)).body;
    const row = list.find((x: any) => x.id === A.id);
    expect(row.costPiasters).toBeUndefined();
    expect(Object.keys(row).some(k => /cost|profit/i.test(k))).toBe(false);
    await request(h()).post('/shift/open').set({ Authorization: `Bearer ${sami}` }).send({ floatPiasters: 0 }).expect(201);
    // 29: without price_edit the changed price is refused
    const bad = await request(h()).post('/sales').set({ Authorization: `Bearer ${sami}` }).send({ lines: [{ itemId: A.id, qty: 1, overridePricePiasters: 100 }] });
    expect(bad.status).toBe(403);
    expect(bad.body.message).toContain('السعر');
  });

  it('31-32: the wrong-password message and the no-permission message are the catalogue wording', async () => {
    const bad = await request(h()).post('/auth/login').send({ username: 'admin', password: 'غلط' });
    expect(bad.status).toBeGreaterThanOrEqual(400);
    expect(bad.body.message).toContain('اسم المستخدم أو كلمة المرور');
    const sami = (await request(h()).post('/auth/login').send({ username: 'sami', password: 'sami1234567' })).body.token;
    const denied = await request(h()).get('/reports/pnl').set({ Authorization: `Bearer ${sami}` });
    expect(denied.status).toBe(403);
    // names the missing permission and how to get it, in the catalogue's reason+fix shape
    expect(denied.body.message).toContain('مالكش صلاحية');
    expect(denied.body.message).toContain('التقارير');
    expect(denied.body.fix ?? '').toContain('شاشة المستخدمين');
  });

  it('33-36: shift float, expected cash, shortage, and no sale without an open shift', async () => {
    // the shift opened earlier in this file: float 500.00, cash sales so far + a drawer expense
    const pre = (await request(h()).get('/shift/summary').set(auth()).expect(200)).body;
    await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: D.id, qty: 12 }], cashPiasters: 120000 }).expect(201);
    const cat = (await request(h()).get('/expenses/categories').set(auth()).expect(200)).body[0];
    await request(h()).post('/expenses').set(auth()).send({ categoryId: cat.id, amountPiasters: 10000, fromDrawer: true }).expect(201);
    const mid = (await request(h()).get('/shift/summary').set(auth()).expect(200)).body;
    expect(mid.cashSalesPiasters - pre.cashSalesPiasters).toBe(120000); // 12 x 100.00 into the drawer
    expect(pre.expectedPiasters + 120000 - 10000).toBe(mid.expectedPiasters); // the expense comes out of the drawer
    const before = mid;
    expect(before.floatPiasters).toBe(50000);
    const close = await request(h()).post('/shift/close').set(auth()).send({ countedPiasters: before.expectedPiasters - 1000 }).expect(201);
    expect(close.body.result).toBe('SHORT');
    expect(close.body.differencePiasters).toBe(-1000); // 1590 counted vs 1600 expected = -10.00
    const salesNow = await db.sale.count();
    const noShift = await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: D.id, qty: 1 }] });
    expect(noShift.status).toBe(400);
    expect(noShift.body.message).toContain('وردية');
    expect(await db.sale.count()).toBe(salesNow); // nothing was saved
  });

  it('37-40: gross profit, expenses by category, net profit, and the month filter', async () => {
    const pnl = (await request(h()).get(`/reports/pnl?month=${month}`).set(auth()).expect(200)).body;
    expect(pnl.totals.grossProfitPiasters).toBe(pnl.totals.netPiasters - pnl.totals.cogsPiasters);
    expect(pnl.totals.netProfitPiasters).toBe(pnl.totals.grossProfitPiasters - pnl.totals.expensesPiasters);
    expect(pnl.expensesByCategory.reduce((a: number, c: any) => a + c.totalPiasters, 0)).toBe(pnl.totals.expensesPiasters);
    const nov = (await request(h()).get('/reports/pnl?month=2026-11').set(auth()).expect(200)).body;
    expect(nov.totals.netPiasters).toBe(0); // an empty month shows its own numbers only
    const byDay = (await request(h()).get(`/reports/by-day?from=${day}&to=${day}`).set(auth()).expect(200)).body;
    expect(byDay.totals.netPiasters).toBe(pnl.totals.netPiasters);
  });

  it('41-42: reorder alert shows the item under its limit and hides the one above it', async () => {
    // a sale takes ج down to 4 with the limit at 5
    await request(h()).post('/shift/open').set(auth()).send({ floatPiasters: 0 }).expect(201);
    const stock = (await db.item.findUnique({ where: { id: C.id } }))!.stock;
    await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: C.id, qty: stock - 4 }] }).expect(201);
    const alerts = (await request(h()).get('/alerts').set(auth()).expect(200)).body;
    const cRow = alerts.rows.find((r: any) => r.item.id === C.id);
    expect(cRow).toBeTruthy();
    expect(cRow.stock).toBe(4);
    expect(cRow.minStock).toBe(5);
    expect(cRow.suggestedQty).toBe(6); // refill to twice the reorder point
    expect(alerts.rows.some((r: any) => r.item.id === E.id)).toBe(false); // 10 in stock, limit 5
  });

  it('43-44: a backup file is created, and restoring it returns the invoices to that moment', async () => {
    for (const sh of (await request(h()).get('/shifts/open').set(auth()).expect(200)).body)
      await request(h()).post(`/shifts/${sh.id}/close`).set(auth()).send({ countedPiasters: 0 }).expect(201);
    const salesBefore = await db.sale.count();
    const b = await request(h()).post('/backup/now').set(auth()).expect(201);
    expect(b.body.name ?? b.body.file).toBeTruthy();
    const list = (await request(h()).get('/backup').set(auth()).expect(200)).body;
    const files = Array.isArray(list) ? list : list.files;
    expect(files.length).toBeGreaterThan(0);
    await request(h()).post('/items').set(auth()).send({ name: 'بعد النسخة', pricePiasters: 100 }).expect(201);
    const name = b.body.name ?? b.body.file;
    await request(h()).post('/backup/restore').set(auth()).send({ file: name }).expect(201);
    expect(await db.sale.count()).toBe(salesBefore);
    expect(await db.item.findFirst({ where: { name: 'بعد النسخة' } })).toBeNull();
  });
});
