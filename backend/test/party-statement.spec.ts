import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * The account statement is read forward: it starts at «رصيد أول المدة» and adds one line at a time, oldest first.
 * The last figure of the running balance and the «المتبقي» on the screen are the same sum, so they cannot disagree;
 * a reversed line stays on the statement, struck through, and the line that cancels it sits under it, so the pair
 * moves the balance exactly once.
 */
describe('account statement: running balance, period, opening and closing', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '', itemId = 0;
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(auth()).send(body);
  const stmt = async (id: number, q = '') => (await request(h).get(`/parties/${id}${q}`).set(auth()).expect(200)).body;
  const at = (y: number, m: number, d: number, hh = 10) => new Date(y, m - 1, d, hh, 0, 0);

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","LoyaltyReset","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    itemId = (await post('/items', { name: 'سكر', barcode: '333', pricePiasters: 10000, costPiasters: 8000 })).body.id;
    await post('/stock/receive', { itemId, qty: 1000 }).expect(201);
    await post('/shift/open', { floatPiasters: 100000 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  /** the balance after every line is the one before it plus its own debit minus its own credit, read oldest first */
  function checkChain(ledger: any[], opening: number) {
    let running = opening;
    for (const row of ledger) {
      running += row.debitPiasters - row.creditPiasters;
      expect(row.balancePiasters).toBe(running);
    }
    return running;
  }

  it('a customer: opening, credit sale, payment, return, and a payment that was reversed', async () => {
    const c = (await post('/parties', { name: 'حسن الجزار', phone: '01000000111', kind: 'CUSTOMER' })).body.id;

    // 1,000 carried over from the old books, dated 1 December
    const opening = (await post(`/parties/${c}/entry`, { kind: 'OPENING', amountPiasters: 100000, note: 'رصيد من البرنامج القديم' })).body;
    await db.partyEntry.update({ where: { id: opening.id }, data: { at: at(2026, 12, 1) } });

    // a credit sale on 2 December: 500 total, 300 of it on the account
    const sale = (await post('/sales', { partyId: c, lines: [{ itemId, qty: 5 }], cashPiasters: 20000 })).body; // 500.00
    const dbSale = (await db.sale.findFirst({ where: { number: sale.number } }))!;
    expect(dbSale.creditPiasters).toBe(30000);
    await db.sale.update({ where: { id: dbSale.id }, data: { at: at(2026, 12, 2) } });

    // he pays 100 on 3 December
    const pay = (await post(`/parties/${c}/entry`, { kind: 'PAYMENT', amountPiasters: 10000 })).body;
    await db.partyEntry.update({ where: { id: pay.id }, data: { at: at(2026, 12, 3) } });

    // one piece comes back on 4 December: what it cancels of the debt comes off the account
    const line = (await db.saleLine.findFirst({ where: { saleId: dbSale.id } }))!;
    const ret = (await post(`/sales/${sale.number}/return`, { lines: [{ saleLineId: line.id, qty: 1 }] })).body;
    const dbReturn = (await db.saleReturn.findFirst({ where: { number: ret.returnNumber } }))!;
    await db.saleReturn.update({ where: { id: dbReturn.id }, data: { at: at(2026, 12, 4) } });
    expect(dbReturn.creditOffsetPiasters).toBeGreaterThan(0);

    // a payment of 40 typed by mistake on 5 December, reversed on 6 December: it must not change the balance
    const wrong = (await post(`/parties/${c}/entry`, { kind: 'PAYMENT', amountPiasters: 4000 })).body;
    await db.partyEntry.update({ where: { id: wrong.id }, data: { at: at(2026, 12, 5) } });
    const afterWrong = (await stmt(c)).remainingPiasters;
    const rev = (await post(`/parties/${c}/entry/${wrong.id}/reverse`, { reason: 'اتسجلت على الحساب الغلط' })).body;
    await db.partyEntry.update({ where: { id: rev.id }, data: { at: at(2026, 12, 6) } });

    const s = await stmt(c);
    // 1,000 + 300 - 100 - (what the return cancelled) ; the 40 and its reversal cancel each other
    const expected = 100000 + 30000 - 10000 - dbReturn.creditOffsetPiasters;

    expect(s.remainingPiasters).toBe(expected);
    // The figures at the top of the screen are one arithmetic, and the screen
    // shows them side by side: what he bought, the balance carried over from the
    // old books (its own line above «دفع»), and what he paid, add up to «المتبقي».
    // A screen that took «دفع» from anywhere else, or dropped the opening line
    // from the header, would break this line.
    const headerOpening = s.entries.filter((e: any) => e.kind === 'OPENING' || e.kind === 'OPENING_REVERSAL')
      .reduce((a: number, e: any) => a + (e.kind === 'OPENING' ? 1 : -1) * e.amountPiasters, 0);
    expect(headerOpening).toBe(100000);
    expect(s.boughtPiasters - s.paidPiasters + headerOpening).toBe(s.remainingPiasters - s.openingBalancePiasters);
    expect(s.closingBalancePiasters).toBe(expected); // the last figure of the statement IS «المتبقي»
    expect(s.openingBalancePiasters).toBe(0);
    expect(s.remainingPiasters).toBe(afterWrong + 4000); // the reversal put the 40 back: it counts once, never twice
    expect(s.ledger.map((r: any) => r.at)).toEqual([...s.ledger.map((r: any) => r.at)].sort()); // oldest first
    expect(checkChain(s.ledger, s.openingBalancePiasters)).toBe(expected);

    const kinds = s.ledger.map((r: any) => r.kind);
    expect(kinds).toEqual(['OPENING', 'SALE_CREDIT', 'PAYMENT', 'SALE_RETURN', 'PAYMENT', 'PAYMENT_REVERSAL']);
    const reversedPay = s.ledger.find((r: any) => r.kind === 'PAYMENT' && r.reversed === true);
    expect(reversedPay).toBeTruthy();
    expect(reversedPay.creditPiasters).toBe(4000);
    expect(s.ledger.find((r: any) => r.kind === 'PAYMENT_REVERSAL').debitPiasters).toBe(4000);
    // the 40 is counted once: the statement carries it, and its cancelling line takes it back
    expect(s.ledger.filter((r: any) => r.kind === 'PAYMENT' || r.kind === 'PAYMENT_REVERSAL')
      .reduce((a: number, r: any) => a + r.debitPiasters - r.creditPiasters, 0)).toBe(-10000);

    // a period inside the account: both ends included, and «رصيد أول المدة» is everything before the first day
    const mid = await stmt(c, '?from=2026-12-03&to=2026-12-04');
    expect(mid.openingBalancePiasters).toBe(100000 + 30000);
    expect(mid.ledger.map((r: any) => r.kind)).toEqual(['PAYMENT', 'SALE_RETURN']);
    expect(mid.closingBalancePiasters).toBe(100000 + 30000 - 10000 - dbReturn.creditOffsetPiasters);
    expect(checkChain(mid.ledger, mid.openingBalancePiasters)).toBe(mid.closingBalancePiasters);

    // one single day: the return on 4 December alone, with the opening balance right before it
    const day = await stmt(c, '?from=2026-12-04&to=2026-12-04');
    expect(day.ledger.map((r: any) => r.kind)).toEqual(['SALE_RETURN']);
    expect(day.openingBalancePiasters).toBe(100000 + 30000 - 10000);
    expect(day.closingBalancePiasters).toBe(day.openingBalancePiasters - dbReturn.creditOffsetPiasters);

    // the first day includes the opening balance itself (the day of «من» is in, not out)
    const firstDay = await stmt(c, '?from=2026-12-01&to=2026-12-01');
    expect(firstDay.ledger.map((r: any) => r.kind)).toEqual(['OPENING']);
    expect(firstDay.openingBalancePiasters).toBe(0);
    expect(firstDay.closingBalancePiasters).toBe(100000);

    // a period that starts after everything leaves no lines and keeps the whole balance as its opening
    const after = await stmt(c, '?from=2026-12-20&to=2026-12-31');
    expect(after.ledger).toEqual([]);
    expect(after.openingBalancePiasters).toBe(expected);
    expect(after.closingBalancePiasters).toBe(expected);

    const bad = await request(h).get(`/parties/${c}?from=2026-12-10&to=2026-12-01`).set(auth());
    expect(bad.status).toBe(400);
  });

  it('a supplier: invoice paid partly at the door, a purchase return, a payment and money he handed back', async () => {
    const sup = (await post('/parties', { name: 'مورد الجملة', kind: 'SUPPLIER' })).body.id;
    const inv = (await post('/purchases', { supplierId: sup, paidPiasters: 600000, paySource: 'OUTSIDE', lines: [{ itemId, qty: 10, costPiasters: 100000 }] })).body; // 10,000, 6,000 paid
    expect(inv.totalPiasters).toBe(1000000);
    await db.purchase.update({ where: { id: inv.id }, data: { at: at(2026, 12, 7) } });

    const invRow = (await db.purchase.findUnique({ where: { id: inv.id }, include: { lines: true } }))!;
    const back = (await post(`/purchases/${inv.number}/return`, { reason: 'تالف', lines: [{ purchaseLineId: invRow.lines[0].id, qty: 1 }] })).body; // 1,000 back
    const dbReturn = (await db.purchaseReturn.findFirst({ where: { number: back.returnNumber } }))!;
    await db.purchaseReturn.update({ where: { id: dbReturn.id }, data: { at: at(2026, 12, 8) } });

    const pay = (await post(`/parties/${sup}/entry`, { kind: 'PAYMENT', amountPiasters: 50000 })).body;
    await db.partyEntry.update({ where: { id: pay.id }, data: { at: at(2026, 12, 9) } });

    const refund = (await post(`/parties/${sup}/entry`, { kind: 'SUPPLIER_REFUND', amountPiasters: 70000, note: 'رجّع فرق' })).body;
    await db.partyEntry.update({ where: { id: refund.id }, data: { at: at(2026, 12, 10) } });

    const s = await stmt(sup);
    // 10,000 - 1,000 returned - 6,000 paid at the door - 500 paid later + 700 he handed back
    expect(s.remainingPiasters).toBe(320000);
    expect(s.closingBalancePiasters).toBe(320000);
    expect(s.boughtPiasters).toBe(900000);
    // the supplier's header is the same arithmetic, with no opening line: what we
    // bought after returns minus what we paid is what is still owed
    expect(s.boughtPiasters - s.paidPiasters).toBe(s.remainingPiasters);
    expect(checkChain(s.ledger, s.openingBalancePiasters)).toBe(320000);
    expect(s.ledger.map((r: any) => r.kind)).toEqual(['PURCHASE_INVOICE', 'PURCHASE_RETURN', 'PAYMENT', 'SUPPLIER_REFUND_UNPAY']);
    expect(s.ledger[0].debitPiasters).toBe(400000); // the unpaid part of the invoice, not the whole 10,000
    expect(s.ledger[3].debitPiasters).toBe(70000); // money back un-pays, so it raises what we owe again

    const mid = await stmt(sup, '?from=2026-12-08&to=2026-12-09');
    expect(mid.openingBalancePiasters).toBe(400000);
    expect(mid.closingBalancePiasters).toBe(400000 - 100000 - 50000);
    expect(checkChain(mid.ledger, mid.openingBalancePiasters)).toBe(mid.closingBalancePiasters);
  });

  it('a supplier who hands back more than we ever paid: the statement ends below zero, the same as «لينا عنده»', async () => {
    const sup = (await post('/parties', { name: 'مورد تاني', kind: 'SUPPLIER' })).body.id;
    const inv = (await post('/purchases', { supplierId: sup, paidPiasters: 0, lines: [{ itemId, qty: 1, costPiasters: 40000 }] })).body; // 400 on account
    await db.purchase.update({ where: { id: inv.id }, data: { at: at(2026, 12, 11) } });
    const refund = (await post(`/parties/${sup}/entry`, { kind: 'SUPPLIER_REFUND', amountPiasters: 70000, note: 'رجّع زيادة' })).body;
    await db.partyEntry.update({ where: { id: refund.id }, data: { at: at(2026, 12, 12) } });

    const s = await stmt(sup);
    expect(s.remainingPiasters).toBe(-30000);
    expect(s.closingBalancePiasters).toBe(-30000);
    expect(s.refundExcessPiasters).toBe(70000);
    expect(checkChain(s.ledger, s.openingBalancePiasters)).toBe(-30000);
    expect(s.ledger.map((r: any) => r.kind)).toEqual(['PURCHASE_INVOICE', 'SUPPLIER_REFUND']);
    expect(s.ledger[1].creditPiasters).toBe(70000); // nothing was paid, so all of it is his money with us
  });
});
