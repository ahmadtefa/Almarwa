import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

describe('roles, cards, returns, reports', () => {
  let app: INestApplication, db: PrismaService, h: any;
  let owner = '', manager = '', cashier = '', cashierId = 0, managerId = 0;
  const A = (t: string) => ({ Authorization: `Bearer ${t}` });
  const login = async (u: string, p: string) => {
    const l = await request(h).post('/auth/login').send({ username: u, password: p }).expect(201);
    if (l.body.mustChangePassword) await request(h).post('/auth/change-password').set(A(l.body.token)).send({ oldPassword: p, newPassword: p + 'x' }).expect(201);
    return l.body.token as string;
  };
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    owner = await login('admin', 'admin1234');
    const mg = await request(h).post('/users').set(A(owner)).send({ username: 'huda', password: 'manager123', fullName: 'هدى', role: 'MANAGER' }).expect(201);
    const cs = await request(h).post('/users').set(A(owner)).send({ username: 'mona', password: 'cashier123', fullName: 'منى', role: 'CASHIER' }).expect(201);
    managerId = mg.body.id; cashierId = cs.body.id;
    manager = await login('huda', 'manager123'); // first login makes him change it to manager123x
    cashier = await login('mona', 'cashier123'); // ... and her to cashier123x
  });
  afterAll(async () => { await app.close(); });

  it('preset permissions per type', async () => {
    manager = (await request(h).post('/auth/login').send({ username: 'huda', password: 'manager123x' })).body.token;
    cashier = (await request(h).post('/auth/login').send({ username: 'mona', password: 'cashier123x' })).body.token;
    // cashier: no reports, no item edit, no stock, no users
    for (const [m, p] of [['get', '/reports/by-day'], ['get', '/reports/stock'], ['get', '/users'], ['get', '/backup']] as const)
      expect((await (request(h) as any)[m](p).set(A(cashier))).status).toBe(403);
    expect((await request(h).post('/items').set(A(cashier)).send({ name: 'x', pricePiasters: 1 })).status).toBe(403);
    expect((await request(h).post('/stock/receive').set(A(cashier)).send({ itemId: 1, qty: 1 })).status).toBe(403);
    // manager: reports, items, stock; not users, settings, backup, licence activation
    expect((await request(h).get('/reports/by-day').set(A(manager))).status).toBe(200);
    const it = await request(h).post('/items').set(A(manager)).send({ name: 'مياه', barcode: '5551', pricePiasters: 1000, costPiasters: 600 });
    expect(it.status).toBe(201);
    expect((await request(h).put(`/items/${it.body.id}`).set(A(manager)).send({ name: 'مياه', pricePiasters: 1000, active: false })).status).toBe(403);
    expect((await request(h).get('/users').set(A(manager))).status).toBe(403);
    expect((await request(h).post('/users').set(A(manager)).send({ username: 'z', password: 'zzzz123456', fullName: 'z' })).status).toBe(403);
    expect((await request(h).put('/settings').set(A(manager)).send({ shopName: 'x' })).status).toBe(403);
    expect((await request(h).post('/backup/now').set(A(manager))).status).toBe(403);
    expect((await request(h).post('/license/activate').set(A(manager)).send({ code: 'x' })).status).toBe(403);
    // owner can do all of it; the last owner cannot be demoted or stopped
    expect((await request(h).put('/settings').set(A(owner)).send({ shopName: 'المروه' })).status).toBe(200);
    const own = (await request(h).get('/users').set(A(owner))).body.find((u: any) => u.username === 'admin');
    expect((await request(h).put(`/users/${own.id}`).set(A(owner)).send({ role: 'MANAGER' })).status).toBe(400);
    expect((await request(h).put(`/users/${own.id}`).set(A(owner)).send({ active: false })).status).toBe(400);
  });

  it('cashier login card: generated or linked, cashiers only, revocable, rate limited', async () => {
    const g = await request(h).put(`/users/${cashierId}/badge`).set(A(owner)).send({}).expect(200);
    expect(g.body.code).toMatch(/^99\d{10}$/);
    const l = await request(h).post('/auth/badge-login').send({ code: g.body.code }).expect(201);
    expect(l.body.role).toBe('CASHIER'); expect(l.body.mustChangePassword).toBe(false);
    expect((await request(h).get('/items').set(A(l.body.token))).status).toBe(200);
    // the code itself is not stored
    expect(JSON.stringify(await db.user.findMany())).not.toContain(g.body.code);
    // linked card from the owner's own printed card
    await request(h).put(`/users/${cashierId}/badge`).set(A(owner)).send({ code: 'CARD-0001' }).expect(200);
    expect((await request(h).post('/auth/badge-login').send({ code: g.body.code })).status).toBe(401); // old code replaced
    await request(h).post('/auth/badge-login').send({ code: 'CARD-0001' }).expect(201);
    // owner and manager cannot hold a card; an item barcode cannot be a card; two cashiers cannot share one
    expect((await request(h).put(`/users/${managerId}/badge`).set(A(owner)).send({ code: 'CARD-0002' })).status).toBe(400);
    expect((await request(h).put(`/users/${cashierId}/badge`).set(A(owner)).send({ code: '5551' })).status).toBe(400);
    expect((await request(h).put(`/users/${cashierId}/badge`).set(A(owner)).send({ code: 'bad code!' })).status).toBe(400);
    const c2 = await request(h).post('/users').set(A(owner)).send({ username: 'sami', password: 'cashier222', fullName: 'سامي', role: 'CASHIER' }).expect(201);
    const dup = await request(h).put(`/users/${c2.body.id}/badge`).set(A(owner)).send({ code: 'CARD-0001' });
    expect(dup.status).toBe(400); expect(dup.body.what).toContain('منى');
    // revoke
    await request(h).delete(`/users/${cashierId}/badge`).set(A(owner)).expect(200);
    const gone = await request(h).post('/auth/badge-login').send({ code: 'CARD-0001' });
    expect(gone.status).toBe(401); expect(gone.body.fix).toContain('صاحب المحل');
    // five wrong scans lock for a minute (even the right card)
    await request(h).put(`/users/${cashierId}/badge`).set(A(owner)).send({ code: 'CARD-0003' }).expect(200);
    for (let i = 0; i < 5; i++) await request(h).post('/auth/badge-login').send({ code: `WRONG-${i}00` });
    expect((await request(h).post('/auth/badge-login').send({ code: 'CARD-0003' })).status).toBe(429);
    await request(h).delete(`/users/${c2.body.id}`).set(A(owner)); // (no such route: harmless)
  });

  it('partial returns add up to exactly what was paid; limits and approval for cashiers', async () => {
    // stock, shifts
    const a = (await request(h).post('/items').set(A(owner)).send({ name: 'شاي', barcode: '111', pricePiasters: 1000, costPiasters: 700 })).body;
    const b = (await request(h).post('/items').set(A(owner)).send({ name: 'جبنة', barcode: '222', unitType: 'WEIGHT', pricePiasters: 28000, costPiasters: 20000 })).body;
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: a.id, qty: 10 }).expect(201);
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: b.id, qty: 5000 }).expect(201);
    cashier = (await request(h).post('/auth/login').send({ username: 'mona', password: 'cashier123x' })).body.token;
    await request(h).post('/shift/open').set(A(cashier)).send({ floatPiasters: 10000 }).expect(201);
    // 3 x 10.00 = 30.00 and 0.350 kg of 280.00 = 98.00 ; invoice discount 3.00 ; total 125.00 paid 130 cash
    const sale = await request(h).post('/sales').set(A(cashier)).send({ lines: [{ itemId: a.id, qty: 3 }, { itemId: b.id, qty: 350 }], discountPiasters: 300, cashPiasters: 13000 }).expect(201);
    expect(sale.body.totalPiasters).toBe(12500); expect(sale.body.changePiasters).toBe(500);
    const n = sale.body.number;
    const doc = (await request(h).get(`/sales/${n}`).set(A(cashier))).body;
    const la = doc.lines.find((l: any) => l.itemId === a.id), lb = doc.lines.find((l: any) => l.itemId === b.id);
    // bad requests
    expect((await request(h).post(`/sales/${n}/return`).set(A(cashier)).send({ lines: [{ saleLineId: la.id, qty: 4 }] })).status).toBe(400);
    expect((await request(h).post(`/sales/${n}/return`).set(A(cashier)).send({ lines: [{ saleLineId: 9999, qty: 1 }] })).status).toBe(400);
    // 1 of 3 teas: 10.00 less its share of the 3.00 discount (10/128 of 3.00 = 0.23) = 9.77 ; stock back
    const r1 = await request(h).post(`/sales/${n}/return`).set(A(cashier)).send({ lines: [{ saleLineId: la.id, qty: 1 }], reason: 'عيب في الصنف', clientKey: 'k1' }).expect(201);
    expect(r1.body.status).toBe('PARTIALLY_RETURNED'); expect(r1.body.refundPiasters).toBe(977);
    const again = await request(h).post(`/sales/${n}/return`).set(A(cashier)).send({ lines: [{ saleLineId: la.id, qty: 1 }], reason: 'عيب في الصنف', clientKey: 'k1' }).expect(201);
    expect(again.body.returnNumber).toBe(r1.body.returnNumber); // same key: no second refund
    expect((await db.item.findUnique({ where: { id: a.id } }))!.stock).toBe(8);
    // damaged weight return: money back, stock not
    const r2 = await request(h).post(`/sales/${n}/return`).set(A(cashier)).send({ lines: [{ saleLineId: lb.id, qty: 100 }], reason: 'تالف', damaged: true }).expect(201);
    // 100 of 350 g of 98.00 = 28.00, less 100/350 of its discount share (98/128 of 3.00 = 2.30) = 0.66 => 27.34
    expect(r2.body.refundPiasters).toBe(2734);
    expect((await db.item.findUnique({ where: { id: b.id } }))!.stock).toBe(5000 - 350);
    // the rest comes back; all returns together equal exactly what was paid
    const r3 = await request(h).post(`/sales/${n}/return`).set(A(cashier)).send({ reason: 'تغيير رأي' });
    // cashier limit is 500.00, this is below it, receipt is fresh: no approval needed
    expect(r3.status).toBe(201); expect(r3.body.status).toBe('RETURNED');
    const docs = await db.saleReturn.findMany({ where: { saleId: doc.id } });
    expect(docs.reduce((x, d) => x + d.refundTotalPiasters, 0)).toBe(12500);
    expect(docs.reduce((x, d) => x + d.refundCashPiasters + d.refundCardPiasters, 0)).toBe(12500);
    expect((await request(h).post(`/sales/${n}/return`).set(A(cashier)).send({})).status).toBe(400);
    // cash drawer: float 100.00 + 125.00 kept cash - 125.00 refunded = 100.00 ; blind close for the cashier
    const c = await request(h).post('/shift/close').set(A(cashier)).send({ countedPiasters: 10000 }).expect(201);
    expect(c.body.result).toBe('MATCH'); expect(c.body.expectedPiasters).toBe(10000); expect(c.body.differencePiasters).toBe(0); // default: cashier sees the drawer
    const sh = await db.shift.findFirst({ orderBy: { id: 'desc' } });
    expect(sh!.expectedPiasters).toBe(10000);

    // approval: a cashier returning more than the limit needs a manager's name and password
    await request(h).put('/settings').set(A(owner)).send({ cashierReturnMaxPiasters: '1000' }).expect(200);
    await request(h).post('/shift/open').set(A(cashier)).send({ floatPiasters: 0 }).expect(201);
    const s2 = (await request(h).post('/sales').set(A(cashier)).send({ lines: [{ itemId: a.id, qty: 2 }], cashPiasters: 2000 }).expect(201)).body;
    const need = await request(h).post(`/sales/${s2.number}/return`).set(A(cashier)).send({ reason: 'غلط' });
    expect(need.status).toBe(403); expect(need.body.code).toBe('NEEDS_APPROVAL');
    expect((await request(h).post(`/sales/${s2.number}/return`).set(A(cashier)).send({ reason: 'غلط', approver: { username: 'mona', password: 'cashier123x' } })).status).toBe(403);
    expect((await request(h).post(`/sales/${s2.number}/return`).set(A(cashier)).send({ reason: 'غلط', approver: { username: 'huda', password: 'wrong' } })).status).toBe(403);
    const ok = await request(h).post(`/sales/${s2.number}/return`).set(A(cashier)).send({ reason: 'غلط', approver: { username: 'huda', password: 'manager123x' } });
    expect(ok.status).toBe(201);
    expect((await db.saleReturn.findFirst({ orderBy: { id: 'desc' } }))!.approvedById).toBe(managerId);
    // a card payment is refunded to the card by default
    const s3 = (await request(h).post('/sales').set(A(cashier)).send({ lines: [{ itemId: a.id, qty: 1 }], cashPiasters: 0, cardPiasters: 1000 }).expect(201)).body;
    const r = await request(h).post(`/sales/${s3.number}/return`).set(A(manager)).send({ reason: 'تغيير رأي' }).expect(400); // manager has no open shift
    expect(r.body.fix).toContain('وردية');
    const r4 = await request(h).post(`/sales/${s3.number}/return`).set(A(cashier)).send({ reason: 'تغيير رأي' }).expect(201);
    expect(r4.body.refundCardPiasters).toBe(1000); expect(r4.body.refundCashPiasters).toBe(0);
  });

  it('reports with from-to dates', async () => {
    const q = (p: string) => request(h).get(p).set(A(owner));
    const today = new Date(); const d = `${today.getFullYear()}-${String(today.getMonth() + 1).padStart(2, '0')}-${String(today.getDate()).padStart(2, '0')}`;
    const day = (await q(`/reports/by-day?from=${d}&to=${d}`)).body;
    expect(day.rows.length).toBe(1);
    expect(day.totals.grossPiasters).toBe(12500 + 2000 + 1000);
    expect(day.totals.returnsPiasters).toBe(12500 + 2000 + 1000); // everything came back
    expect(day.totals.netPiasters).toBe(0);
    expect(typeof day.totals.profitPiasters).toBe('number');
    const items = (await q(`/reports/by-item?from=${d}&to=${d}`)).body.rows;
    expect(items.find((r: any) => r.name === 'شاي').qty).toBe(3 + 2 + 1);
    expect(items.find((r: any) => r.name === 'شاي').returnedQty).toBe(6);
    const cs = (await q(`/reports/by-cashier?from=${d}&to=${d}`)).body.rows;
    expect(cs.find((r: any) => r.name === 'منى').count).toBe(3);
    expect((await q(`/reports/shifts?from=${d}&to=${d}`)).body.rows.length).toBe(2);
    const rt = (await q(`/reports/returns?from=${d}&to=${d}`)).body;
    expect(rt.rows.length).toBe(5); expect(rt.byReason['تالف'].count).toBe(1);
    expect((await q('/reports/stock')).body.itemCount).toBe(3);
    // bad ranges
    expect((await q('/reports/by-day?from=2026-02-01&to=2026-01-01')).status).toBe(400);
    expect((await q('/reports/by-day?from=abc')).body.fix).toContain('التقويم');
    expect((await q('/reports/by-day?from=2020-01-01&to=2026-01-01')).status).toBe(400);
    // an empty range gives empty rows, not an error
    expect((await q('/reports/by-day?from=2001-01-01&to=2001-01-31')).body.rows).toEqual([]);
  });

  it('shop logo: only a real PNG or JPG, owner only', async () => {
    const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg==', 'base64');
    expect((await request(h).put('/settings/logo').set(A(manager)).send({ data: png.toString('base64') })).status).toBe(403);
    expect((await request(h).put('/settings/logo').set(A(owner)).send({ data: Buffer.from('hello world').toString('base64') })).status).toBe(400);
    expect((await request(h).put('/settings/logo').set(A(owner)).send({ data: png.toString('base64') })).status).toBe(200);
    expect((await request(h).get('/settings/logo').set(A(cashier))).body.data).toBe(png.toString('base64'));
    await request(h).delete('/settings/logo').set(A(owner)).expect(200);
    expect((await request(h).get('/settings/logo').set(A(cashier))).body.data).toBeNull();
  });

  it('profile photo: own picture only, real PNG/JPG, survives in the user row', async () => {
    const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg==', 'base64').toString('base64');
    expect((await request(h).put('/profile/photo').set(A(cashier)).send({ data: Buffer.from('nope').toString('base64') })).status).toBe(400);
    expect((await request(h).put('/profile/photo').set(A(cashier)).send({ data: png })).status).toBe(200);
    expect((await request(h).get('/profile/photo').set(A(cashier))).body.data).toBe(png);
    expect((await request(h).get('/profile/photo').set(A(manager))).body.data).toBeNull(); // not shared
    expect(JSON.stringify((await request(h).get('/users').set(A(owner))).body)).not.toContain(png); // never in the user list
    await request(h).delete('/profile/photo').set(A(cashier)).expect(200);
    expect((await request(h).get('/profile/photo').set(A(cashier))).body.data).toBeNull();
  });

  it('product picture: items_edit only, real image, kept out of lists and receipts, versioned', async () => {
    const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg==', 'base64').toString('base64');
    const it = (await db.item.findFirst())!;
    expect((await request(h).put(`/items/${it.id}/image`).set(A(cashier)).send({ data: png })).status).toBe(403);
    expect((await request(h).put(`/items/${it.id}/image`).set(A(manager)).send({ data: Buffer.from('nope').toString('base64') })).status).toBe(400);
    const ok = await request(h).put(`/items/${it.id}/image`).set(A(manager)).send({ data: png }).expect(200);
    const list = (await request(h).get('/items').set(A(cashier))).body.find((x: any) => x.id === it.id);
    expect(list.imageV).toBe(ok.body.v); expect(JSON.stringify(list)).not.toContain(png);
    expect((await request(h).get(`/items/${it.id}/image`).set(A(cashier))).body.data).toBe(png);
    await request(h).delete(`/items/${it.id}/image`).set(A(manager)).expect(200);
    expect((await request(h).get('/items').set(A(cashier))).body.find((x: any) => x.id === it.id).imageV).toBeNull();
  });

  it('cashier discount cap counts line + invoice discount; last unit sold twice ends at 0', async () => {
    await request(h).post('/settings').set(A(owner)).send({}).catch(() => {});
    await request(h).put('/settings').set(A(owner)).send({ maxDiscountPct: '10' }).expect(200);
    await request(h).post('/shift/open').set(A(cashier)).send({ floatPiasters: 0 }); // may already be open
    const it = (await request(h).post('/items').set(A(owner)).send({ name: 'خصم-اختبار', pricePiasters: 10000 }).expect(201)).body;
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 5 }).expect(201);
    // 9% on the line + 9% on the invoice = about 17% of the undiscounted total: refused for a cashier
    const over = await request(h).post('/sales').set(A(cashier)).send({ lines: [{ itemId: it.id, qty: 1, lineDiscountPiasters: 900 }], discountPiasters: 819, cashPiasters: 10000, clientKey: 'cap-1' });
    expect(over.status).toBe(403); expect(over.body.fix).toBeTruthy();
    // a 100% line discount is refused too
    expect((await request(h).post('/sales').set(A(cashier)).send({ lines: [{ itemId: it.id, qty: 1, lineDiscountPiasters: 10000 }], cashPiasters: 0, clientKey: 'cap-2' })).status).toBe(403);
    await request(h).post('/sales').set(A(cashier)).send({ lines: [{ itemId: it.id, qty: 1, lineDiscountPiasters: 500 }], discountPiasters: 500, cashPiasters: 9000, clientKey: 'cap-3' }).expect(201);
    // owner is not capped
    await request(h).post('/sales').set(A(owner)).send({ lines: [{ itemId: it.id, qty: 1, lineDiscountPiasters: 5000 }], cashPiasters: 5000, clientKey: 'cap-4' }).catch(() => {});
    // last unit, two cashiers at once
    const cur = (await request(h).get(`/items/${it.id}`).set(A(owner))).body?.stock;
    await db.item.update({ where: { id: it.id }, data: { stock: 1 } });
    const rs = await Promise.all([1, 2].map(k => request(h).post('/sales').set(A(cashier)).send({ lines: [{ itemId: it.id, qty: 1 }], cashPiasters: 10000, clientKey: `last-${k}` })));
    expect(rs.map(r => r.status).sort()).toEqual([201, 400]);
    expect((await db.item.findUnique({ where: { id: it.id } }))!.stock).toBe(0);
    void cur;
  });

  it('cashier never receives cost, profit or margin (server-side), others do', async () => {
    const it = (await request(h).post('/items').set(A(owner)).send({ name: 'تكلفة-اختبار', barcode: '6290000000017', pricePiasters: 5000, costPiasters: 3000 }).expect(201)).body;
    expect(it.costPiasters).toBe(3000);
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: it.id, qty: 10 }).expect(201);
    await request(h).post('/shift/open').set(A(cashier)).send({ floatPiasters: 0 }); // may already be open
    const bad = /cost|profit|margin/i;
    const seen: string[] = [];
    const chk = (label: string, r: any) => { expect([label, r.status < 400]).toEqual([label, true]); seen.push(label); expect([label, bad.test(JSON.stringify(r.body))]).toEqual([label, false]); };
    chk('items list', await request(h).get('/items').set(A(cashier)));
    chk('items search', await request(h).get('/items?q=' + encodeURIComponent('تكلفة')).set(A(cashier)));
    chk('barcode', await request(h).get('/items/6290000000017').set(A(cashier)).then(r => r.status === 404 ? request(h).get('/items/barcode/6290000000017').set(A(cashier)) : r));
    const sale = await request(h).post('/sales').set(A(cashier)).send({ lines: [{ itemId: it.id, qty: 1 }], cashPiasters: 5000, clientKey: 'nc-1' }).expect(201);
    chk('sale response', sale);
    chk('sale by number', await request(h).get(`/sales/${sale.body.number}`).set(A(cashier)));
    chk('my last sale', await request(h).get('/sales/mine/last').set(A(cashier)));
    await request(h).put('/settings').set(A(owner)).send({ cashierReturnMaxPiasters: '50000' }).expect(200);
    const ret = await request(h).post(`/sales/${sale.body.number}/return`).set(A(cashier)).send({ lines: [{ saleLineId: sale.body.lines[0].id, qty: 1 }], reason: 'اختبار', clientKey: 'nc-r' });
    chk('return response', ret);
    for (const p of ['/stock', '/stock/low', '/stock/moves', '/categories', '/settings', '/shift', '/auth/me'])
      { const r = await request(h).get(p).set(A(cashier)); if (r.status < 400) chk(p, r); }
    // reports and exports are closed to cashiers altogether
    for (const p of ['by-day', 'by-item', 'by-cashier', 'shifts', 'stock', 'stock-value', 'daily', 'returns'])
      expect((await request(h).get(`/reports/${p}`).set(A(cashier))).status).toBe(403);
    expect((await request(h).put(`/items/${it.id}`).set(A(cashier)).send({ costPiasters: 1 })).status).toBe(403);
    // owner and manager still get cost and profit
    expect((await request(h).get('/items?q=' + encodeURIComponent('تكلفة')).set(A(manager))).body[0].costPiasters).toBe(3000);
    expect(JSON.stringify((await request(h).get('/reports/by-day').set(A(manager))).body)).toMatch(/profit/i);
    expect(seen.length).toBeGreaterThan(6);
  });
});
