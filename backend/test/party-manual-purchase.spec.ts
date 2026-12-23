import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * «بضاعة اتسلمت (آجل)» is goods the supplier handed over and we still owe for: an opening balance, or a delivery
 * that came without a printed invoice. It raises what we owe him exactly like an invoice does, and it is paid the
 * same way. The invoice's own share is never counted twice, and a voided invoice leaves nothing behind.
 */
describe('goods received by hand raise the supplier balance', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '', acct = '', sup = 0, itemId = 0;
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(auth()).send(body);
  const stmt = async () => (await request(h).get(`/parties/${sup}`).set(auth()).expect(200)).body;

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleLine","Sale","PartyEntry","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    await post('/users', { username: 'acc1', password: 'passw0rd1!', fullName: 'محاسب', job: 'ACCOUNTANT' }).expect(201);
    await db.user.updateMany({ data: { mustChangePassword: false } });
    acct = (await request(h).post('/auth/login').send({ username: 'acc1', password: 'passw0rd1!' })).body.token;
    itemId = (await post('/items', { name: 'شاي', barcode: '111', pricePiasters: 1000, costPiasters: 700 })).body.id;
    await post('/stock/receive', { itemId, qty: 1000 }).expect(201);
    await post('/shift/open', { floatPiasters: 10000 }).expect(201);
    sup = (await post('/parties', { name: 'شركة النيل', kind: 'SUPPLIER' })).body.id;
  });
  afterAll(async () => { await app.close(); });

  it('a delivery typed by hand is what we owe, and it can be paid', async () => {
    await post(`/parties/${sup}/entry`, { kind: 'PURCHASE', amountPiasters: 100000, note: 'رصيد افتتاحي' }).expect(201);
    let s = await stmt();
    expect(s.remainingPiasters).toBe(100000);
    expect(s.boughtPiasters).toBe(100000);
    // paying it was refused before, because the balance did not know about the delivery
    await post(`/parties/${sup}/entry`, { kind: 'PAYMENT', amountPiasters: 40000 }).expect(201);
    s = await stmt();
    expect(s.remainingPiasters).toBe(60000);
    expect(s.paidPiasters).toBe(40000);
  });

  it('an invoice adds its unpaid part once, not twice, and a return comes off once', async () => {
    const p = (await post('/purchases', { supplierId: sup, paidPiasters: 20000, paySource: 'OUTSIDE', lines: [{ itemId, qty: 10, costPiasters: 10000 }] })).body; // 1,000, 200 at the door
    expect(p.creditPiasters).toBe(80000);
    let s = await stmt();
    expect(s.remainingPiasters).toBe(60000 + 80000);
    expect(s.boughtPiasters).toBe(100000 + 100000);
    expect(s.paidPiasters).toBe(40000 + 20000);
    const line = (await db.purchaseLine.findFirst({ where: { purchaseId: p.id } }))!;
    await post(`/purchases/${p.number}/return`, { reason: 'تالف', lines: [{ purchaseLineId: line.id, qty: 1 }] }).expect(201); // 100 back
    s = await stmt();
    expect(s.remainingPiasters).toBe(60000 + 80000 - 10000);
  });

  it('a voided invoice leaves the balance exactly as it was', async () => {
    const before = (await stmt()).remainingPiasters;
    const p = (await post('/purchases', { supplierId: sup, paidPiasters: 0, lines: [{ itemId, qty: 5, costPiasters: 5000 }] })).body; // 250 on account
    expect((await stmt()).remainingPiasters).toBe(before + 25000);
    await post(`/purchases/${p.number}/void`, { reason: 'اتسجلت غلط' }).expect(201);
    expect((await stmt()).remainingPiasters).toBe(before);
  });

  it('the accounts list shows the same number, and it still holds after a payment is reversed', async () => {
    const row = (await request(h).get('/parties/balances').set(auth()).expect(200)).body.rows.find((x: any) => x.id === sup);
    expect(row.remainingPiasters).toBe((await stmt()).remainingPiasters);
    const pay = (await post(`/parties/${sup}/entry`, { kind: 'PAYMENT', amountPiasters: 30000 })).body;
    const afterPay = (await stmt()).remainingPiasters;
    await post(`/parties/${sup}/entry/${pay.id}/reverse`, { reason: 'اتدفعت مرتين' }).expect(201);
    expect((await stmt()).remainingPiasters).toBe(afterPay + 30000);
  });

  it('the «المشتريات» column in the list says the same number as the statement', async () => {
    const rows = (await request(h).get('/parties?kind=SUPPLIER&sort=value').set(auth()).expect(200)).body;
    const row = rows.find((x: any) => x.id === sup);
    expect(row.purchasesPiasters).toBe((await stmt()).boughtPiasters);
  });

  it('a delivery typed by hand that was wrong is reversed by a matching line, never deleted', async () => {
    const s2 = (await post('/parties', { name: 'مورد العكس', kind: 'SUPPLIER' })).body.id;
    const st2 = async () => (await request(h).get(`/parties/${s2}`).set(auth()).expect(200)).body;
    const p = (await post(`/parties/${s2}/entry`, { kind: 'PURCHASE', amountPiasters: 250000, note: 'بضاعة بدون فاتورة' })).body;
    expect((await st2()).remainingPiasters).toBe(250000);
    await post(`/parties/${s2}/entry/${p.id}/reverse`, { reason: 'اتسجلت مرتين' }).expect(201);
    const after = await st2();
    expect(after.remainingPiasters).toBe(0);
    expect(after.boughtPiasters).toBe(0);
    expect(after.entries).toHaveLength(2); // nothing deleted
    expect(after.entries.find((e: any) => e.id === p.id).reversed).toBe(true);
    const rev = after.entries.find((e: any) => e.kind === 'PURCHASE_REVERSAL');
    expect(rev).toMatchObject({ amountPiasters: 250000, reversesId: p.id });
    expect(rev.note).toContain('اتسجلت مرتين');
    const again = await post(`/parties/${s2}/entry/${p.id}/reverse`, { reason: 'تاني' }).expect(409);
    expect(again.body.message).toContain('اتعكست قبل كده');
    // the accounts list agrees after the reversal
    const row = (await request(h).get('/parties/balances').set(auth()).expect(200)).body.rows.find((x: any) => x.id === s2);
    expect(row).toBeUndefined(); // nothing left to show: the balance is zero again
    const list = (await request(h).get('/parties?kind=SUPPLIER').set(auth()).expect(200)).body;
    expect(list.find((x: any) => x.id === s2).purchasesPiasters).toBe((await st2()).boughtPiasters);
  });

  it('the «بضاعة» line of a purchase invoice is not reversed here: it is corrected from the invoice', async () => {
    const s3 = (await post('/parties', { name: 'مورد الفواتير', kind: 'SUPPLIER' })).body.id;
    await post('/purchases', { supplierId: s3, paidPiasters: 0, lines: [{ itemId, qty: 2, costPiasters: 5000 }] }).expect(201); // 100 on account
    const st3 = (await request(h).get(`/parties/${s3}`).set(auth()).expect(200)).body;
    const line = st3.entries.find((e: any) => e.kind === 'PURCHASE');
    expect(line.manual).toBe(false);
    const r = await post(`/parties/${s3}/entry/${line.id}/reverse`, { reason: 'غلط' }).expect(400);
    expect(r.body.message).toContain('فاتورة شراء');
    expect((await request(h).get(`/parties/${s3}`).set(auth())).body.remainingPiasters).toBe(10000);
  });

  it('a reversal needs the cancel-invoice permission and is written in the log', async () => {
    const s4 = (await post('/parties', { name: 'مورد الصلاحية', kind: 'SUPPLIER' })).body.id;
    const p = (await post(`/parties/${s4}/entry`, { kind: 'PURCHASE', amountPiasters: 30000, note: 'رصيد افتتاحي' })).body;
    await request(h).post(`/parties/${s4}/entry/${p.id}/reverse`).set({ Authorization: `Bearer ${acct}` }).send({ reason: 'محاولة' }).expect(403);
    expect((await request(h).get(`/parties/${s4}`).set(auth())).body.entries).toHaveLength(1);
    await post(`/parties/${s4}/entry/${p.id}/reverse`, { reason: 'بضاعة غلط' }).expect(201);
    const log = (await request(h).get('/audit?action=party_purchase_reverse').set(auth()).expect(200)).body;
    const rows = Array.isArray(log) ? log : log.rows;
    expect(rows.some((x: any) => x.ref === String(p.id) && x.amountPiasters === 30000 && x.detail.includes('بضاعة غلط'))).toBe(true);
  });
});
