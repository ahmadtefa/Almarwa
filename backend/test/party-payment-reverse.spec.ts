import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * A wrong payment on a customer or supplier account is never deleted or edited. It is reversed: a second line cancels it,
 * with a reason and a name, the balance comes back, and cash that went through a drawer goes back through the open drawer.
 */
describe('reversing a payment on a customer or supplier account', () => {
  let app: INestApplication, db: PrismaService, h: any, owner = '', acct = '', itemId = 0;
  const A = (t: string) => ({ Authorization: `Bearer ${t}` });
  const post = (t: string, url: string, body: any = {}) => request(h).post(url).set(A(t)).send(body);
  const get = (t: string, url: string) => request(h).get(url).set(A(t));
  const stmt = async (id: number) => (await get(owner, `/parties/${id}`).expect(200)).body;
  const expected = async () => (await get(owner, '/shift/summary').expect(200)).body.expectedPiasters as number;

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","AuditLog","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    owner = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    await post(owner, '/users', { username: 'acc1', password: 'passw0rd1!', fullName: 'محاسب', job: 'ACCOUNTANT' }).expect(201);
    await db.user.updateMany({ data: { mustChangePassword: false } });
    acct = (await request(h).post('/auth/login').send({ username: 'acc1', password: 'passw0rd1!' })).body.token;
    itemId = (await post(owner, '/items', { name: 'شاي', barcode: '111', pricePiasters: 1000, costPiasters: 700 })).body.id;
    await post(owner, '/stock/receive', { itemId, qty: 1000 }).expect(201);
    await post(owner, '/shift/open', { floatPiasters: 10000 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('a customer payment is cancelled by a second line: the balance comes back and both lines stay', async () => {
    const c = (await post(owner, '/parties', { name: 'سوبر ماركت السلام', kind: 'CUSTOMER', phone: '01000000001' })).body;
    await post(owner, '/sales', { partyId: c.id, lines: [{ itemId, qty: 10 }], cashPiasters: 0 }).expect(201); // 10,000 on his account
    const pay = (await post(owner, `/parties/${c.id}/entry`, { kind: 'PAYMENT', amountPiasters: 4000 }).expect(201)).body;
    expect((await stmt(c.id)).remainingPiasters).toBe(6000);

    await post(owner, `/parties/${c.id}/entry/${pay.id}/reverse`, { reason: 'اتسجلت على العميل الغلط' }).expect(201);
    const s = await stmt(c.id);
    expect(s.remainingPiasters).toBe(10000);
    expect(s.paidPiasters).toBe(0);
    expect(s.entries).toHaveLength(2); // nothing deleted
    expect(s.entries.find((e: any) => e.id === pay.id).reversed).toBe(true);
    const rev = s.entries.find((e: any) => e.kind === 'PAYMENT_REVERSAL');
    expect(rev).toMatchObject({ amountPiasters: 4000, reversesId: pay.id });
    expect(rev.note).toContain('اتسجلت على العميل الغلط');
    // the account list shows the same balance
    const row = (await get(owner, '/parties/balances').expect(200)).body.rows.find((r: any) => r.id === c.id);
    expect(row.remainingPiasters).toBe(10000);
  });

  it('a payment is reversed once, a reason is required, and only payments can be reversed', async () => {
    const c = (await post(owner, '/parties', { name: 'عميل تاني', kind: 'CUSTOMER', phone: '01000000002' })).body;
    await post(owner, '/sales', { partyId: c.id, lines: [{ itemId, qty: 2 }], cashPiasters: 0 }).expect(201);
    const pay = (await post(owner, `/parties/${c.id}/entry`, { kind: 'PAYMENT', amountPiasters: 500 }).expect(201)).body;
    const noReason = await post(owner, `/parties/${c.id}/entry/${pay.id}/reverse`, { reason: ' ' }).expect(400);
    expect(noReason.body.message).toContain('سبب');
    await post(owner, `/parties/${c.id}/entry/${pay.id}/reverse`, { reason: 'غلط' }).expect(201);
    const again = await post(owner, `/parties/${c.id}/entry/${pay.id}/reverse`, { reason: 'تاني' }).expect(409);
    expect(again.body.message).toContain('اتعكست قبل كده');
    expect((await stmt(c.id)).remainingPiasters).toBe(2000);
    // the reversal line itself cannot be reversed
    const rev = (await stmt(c.id)).entries.find((e: any) => e.kind === 'PAYMENT_REVERSAL');
    const r2 = await post(owner, `/parties/${c.id}/entry/${rev.id}/reverse`, { reason: 'x1' }).expect(400);
    expect(r2.body.message).toContain('الرصيد الافتتاحي والمبلغ المسترد بس');
    // and a payment of another account is not found under this one
    const other = (await post(owner, '/parties', { name: 'عميل تالت', kind: 'CUSTOMER', phone: '01000000003' })).body;
    await post(owner, `/parties/${other.id}/entry/${pay.id}/reverse`, { reason: 'غلط' }).expect(404);
  });

  it('a supplier payment from the drawer: reversing puts the cash back in the open drawer', async () => {
    const sup = (await post(owner, '/parties', { name: 'شركة النيل', kind: 'SUPPLIER' })).body;
    await post(owner, '/purchases', { supplierId: sup.id, paidPiasters: 0, paySource: 'CREDIT', lines: [{ itemId, qty: 10, costPiasters: 1000 }] }).expect(201); // owes 10,000
    const before = await expected();
    const pay = (await post(owner, `/parties/${sup.id}/entry`, { kind: 'PAYMENT', amountPiasters: 3000, fromDrawer: true }).expect(201)).body;
    expect(await expected()).toBe(before - 3000);
    expect((await stmt(sup.id)).remainingPiasters).toBe(7000);

    await post(owner, `/parties/${sup.id}/entry/${pay.id}/reverse`, { reason: 'اتدفعت مرتين' }).expect(201);
    expect(await expected()).toBe(before); // the cash is back
    const s = await stmt(sup.id);
    expect(s.remainingPiasters).toBe(10000);
    expect(s.paidPiasters).toBe(0);
  });

  it('a customer payment into the drawer: reversing takes the cash out again', async () => {
    const c = (await post(owner, '/parties', { name: 'عميل الدرج', kind: 'CUSTOMER', phone: '01000000004' })).body;
    await post(owner, '/sales', { partyId: c.id, lines: [{ itemId, qty: 3 }], cashPiasters: 0 }).expect(201);
    const before = await expected();
    const pay = (await post(owner, `/parties/${c.id}/entry`, { kind: 'PAYMENT', amountPiasters: 1000, fromDrawer: true }).expect(201)).body;
    expect(await expected()).toBe(before + 1000);
    await post(owner, `/parties/${c.id}/entry/${pay.id}/reverse`, { reason: 'العميل ما دفعش' }).expect(201);
    expect(await expected()).toBe(before);
  });

  it('it is written in the log, and a user without the cancel-invoice permission cannot do it', async () => {
    const c = (await post(owner, '/parties', { name: 'عميل السجل', kind: 'CUSTOMER', phone: '01000000005' })).body;
    await post(owner, '/sales', { partyId: c.id, lines: [{ itemId, qty: 1 }], cashPiasters: 0 }).expect(201);
    const pay = (await post(owner, `/parties/${c.id}/entry`, { kind: 'PAYMENT', amountPiasters: 200 }).expect(201)).body;
    const no = await post(acct, `/parties/${c.id}/entry/${pay.id}/reverse`, { reason: 'محاولة' }).expect(403);
    expect(no.body.message).toBeTruthy();
    expect((await stmt(c.id)).entries).toHaveLength(1);
    await post(owner, `/parties/${c.id}/entry/${pay.id}/reverse`, { reason: 'دفعة غلط' }).expect(201);
    const log = (await get(owner, '/audit?action=party_payment_reverse').expect(200)).body;
    const rows = Array.isArray(log) ? log : log.rows;
    expect(rows.some((r: any) => r.ref === String(pay.id) && r.amountPiasters === 200 && r.detail.includes('دفعة غلط'))).toBe(true);
  });

  it('a payment that went through a drawer cannot be reversed with no open shift, and nothing changes', async () => {
    const c = (await post(owner, '/parties', { name: 'عميل الوردية', kind: 'CUSTOMER', phone: '01000000006' })).body;
    await post(owner, '/sales', { partyId: c.id, lines: [{ itemId, qty: 1 }], cashPiasters: 0 }).expect(201);
    const pay = (await post(owner, `/parties/${c.id}/entry`, { kind: 'PAYMENT', amountPiasters: 300, fromDrawer: true }).expect(201)).body;
    const sm = await get(owner, '/shift/summary').expect(200);
    await post(owner, '/shift/close', { countedPiasters: sm.body.expectedPiasters }).expect(201);
    const r = await post(owner, `/parties/${c.id}/entry/${pay.id}/reverse`, { reason: 'غلط' }).expect(400);
    expect(r.body.message).toContain('وردية');
    const s = await stmt(c.id);
    expect(s.entries).toHaveLength(1);
    expect(s.entries[0].reversed).toBe(false);
    await post(owner, '/shift/open', { floatPiasters: 0 }).expect(201);
    await post(owner, `/parties/${c.id}/entry/${pay.id}/reverse`, { reason: 'غلط' }).expect(201); // fine once a shift is open
  });

  it('two reversals at the same moment: one wins, the other is told it is already reversed', async () => {
    const c = (await post(owner, '/parties', { name: 'عميل السباق', kind: 'CUSTOMER', phone: '01000000007' })).body;
    await post(owner, '/sales', { partyId: c.id, lines: [{ itemId, qty: 1 }], cashPiasters: 0 }).expect(201);
    const pay = (await post(owner, `/parties/${c.id}/entry`, { kind: 'PAYMENT', amountPiasters: 400 }).expect(201)).body;
    const rs = await Promise.all([1, 2].map(() => post(owner, `/parties/${c.id}/entry/${pay.id}/reverse`, { reason: 'غلط' })));
    expect(rs.map(r => r.status).sort()).toEqual([201, 409]);
    expect((await stmt(c.id)).remainingPiasters).toBe(1000);
  });
});
