import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * The owner's rule for a supplier balance: money the supplier hands back settles what we paid first, up to zero, and
 * only what is left over after that becomes a balance in our favour.
 *   paid_effective = paid - refunded (never below zero)   excess = refunded - paid (when it is above zero)
 *   supplier balance = (bought - returned) - paid_effective - excess
 */
describe("the owner's supplier refund rule", () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '', itemId = 0;
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(auth()).send(body);
  const stmt = async (id: number) => (await request(h).get(`/parties/${id}`).set(auth()).expect(200)).body;

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleLine","Sale","PartyEntry","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    itemId = (await post('/items', { name: 'سمنة', barcode: '555', pricePiasters: 12000, costPiasters: 11400 })).body.id;
    await post('/stock/receive', { itemId, qty: 5000 }).expect(201);
    await post('/shift/open', { floatPiasters: 50000 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('case (أ): bought 11,400, returned 11,400, paid 6,000, refunded 6,000 leaves zero, never minus 12,000', async () => {
    const sup = (await post('/parties', { name: 'مورد السمنة', kind: 'SUPPLIER' })).body.id;
    const p = (await post('/purchases', { supplierId: sup, paidPiasters: 600000, paySource: 'OUTSIDE', lines: [{ itemId, qty: 1, costPiasters: 1140000 }] })).body;
    expect(p.totalPiasters).toBe(1140000);
    const line = (await db.purchaseLine.findFirst({ where: { purchaseId: p.id } }))!;
    await post(`/purchases/${p.number}/return`, { reason: 'رجعت كلها', lines: [{ purchaseLineId: line.id, qty: 1 }] }).expect(201);
    // the supplier hands the 6,000 back
    await post(`/parties/${sup}/entry`, { kind: 'SUPPLIER_REFUND', amountPiasters: 600000, note: 'رجّع المدفوع' }).expect(201);
    const s = await stmt(sup);
    expect(s.boughtPiasters).toBe(0);
    expect(s.paidPiasters).toBe(0);        // 6,000 paid, 6,000 came back: nothing is paid any more
    expect(s.remainingPiasters).toBe(0);   // not -12,000
    const b = (await request(h).get('/parties/balances').set(auth()).expect(200)).body;
    expect(b.payablesPiasters).toBe(0);
  });

  it('case (ب): we owe 400, paid nothing, he gives back 700: the balance is -300, his money with us', async () => {
    const sup = (await post('/parties', { name: 'مورد تاني', kind: 'SUPPLIER' })).body.id;
    await post('/purchases', { supplierId: sup, paidPiasters: 0, lines: [{ itemId, qty: 1, costPiasters: 40000 }] }).expect(201); // 400 on account
    expect((await stmt(sup)).remainingPiasters).toBe(40000);
    const r = (await post(`/parties/${sup}/entry`, { kind: 'SUPPLIER_REFUND', amountPiasters: 70000, note: 'رجّع زيادة' })).body;
    expect(r.remainingPiasters).toBe(-30000); // -300: we are owed 300
    const s = await stmt(sup);
    expect(s.remainingPiasters).toBe(-30000);
    expect(s.refundExcessPiasters).toBe(70000); // nothing was paid, so all of it is an excess
    expect(s.paidPiasters).toBe(0);
    const b = (await request(h).get('/parties/balances').set(auth()).expect(200)).body;
    expect(b.payablesPiasters).toBe(0); // a supplier in our favour is not a payable
  });

  it('a customer opening balance raises what he owes, needs a reason, and is reversed like any other line', async () => {
    const cust = (await post('/parties', { name: 'عميل قديم', kind: 'CUSTOMER', phone: '01000000077' })).body.id;
    await post(`/parties/${cust}/entry`, { kind: 'OPENING', amountPiasters: 50000 }).expect(400); // no reason
    await post(`/parties/${cust}/entry`, { kind: 'OPENING', amountPiasters: 50000, note: 'رصيد من البرنامج القديم' }).expect(201);
    let s = await stmt(cust);
    expect(s.remainingPiasters).toBe(50000);
    expect(s.boughtPiasters).toBe(0); // not a purchase: the «المشتريات» column does not move
    const b = (await request(h).get('/parties/balances').set(auth()).expect(200)).body;
    expect(b.receivablesPiasters).toBe(50000);
    const opening = s.entries.find((e: any) => e.kind === 'OPENING');
    await post(`/parties/${cust}/entry/${opening.id}/reverse`, { reason: 'الرصيد ده كان لعميل تاني' }).expect(201);
    s = await stmt(cust);
    expect(s.remainingPiasters).toBe(0);
    expect(s.entries.find((e: any) => e.kind === 'OPENING').reversed).toBe(true);
    expect(s.entries.find((e: any) => e.kind === 'OPENING_REVERSAL').note).toContain('عميل تاني');
    await post(`/parties/${cust}/entry/${opening.id}/reverse`, { reason: 'تاني' }).expect(409);
  });

  it('a supplier cannot take an opening balance, a customer cannot take money back, and a cashier cannot type either', async () => {
    const sup = (await post('/parties', { name: 'مورد الصلاحية', kind: 'SUPPLIER' })).body.id;
    const cust = (await post('/parties', { name: 'عميل الصلاحية', kind: 'CUSTOMER', phone: '01000000088' })).body.id;
    await post(`/parties/${sup}/entry`, { kind: 'OPENING', amountPiasters: 1000, note: 'غلط' }).expect(400);
    await post(`/parties/${cust}/entry`, { kind: 'SUPPLIER_REFUND', amountPiasters: 1000, note: 'غلط' }).expect(400);
    await post('/users', { username: 'kash7', password: 'passw0rd1!', fullName: 'كاشير', job: 'CASHIER' }).expect(201);
    await db.user.updateMany({ data: { mustChangePassword: false } });
    const cTok = (await request(h).post('/auth/login').send({ username: 'kash7', password: 'passw0rd1!' })).body.token;
    const r = await request(h).post(`/parties/${cust}/entry`).set({ Authorization: `Bearer ${cTok}` }).send({ kind: 'OPENING', amountPiasters: 1000, note: 'محاولة' });
    expect(r.status).toBe(403);
  });
});
