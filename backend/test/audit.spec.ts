import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

describe('سجل العمليات: sensitive actions are recorded, owner only', () => {
  let app: INestApplication, tok = '', db: PrismaService;
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "AuditLog","PurchaseLine","Purchase","StockAlert","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","DrawerMove","Shift","Item","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    await request(h()).post('/shift/open').set(A()).send({ floatPiasters: 100000 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('void, price override, big discount, write-off and drawer move each leave a row with the amount; filters work', async () => {
    await request(h()).put('/settings').set(A()).send({ maxDiscountPct: '10' }).expect(200);
    const it1 = (await request(h()).post('/items').set(A()).send({ name: 'رز', pricePiasters: 1000, costPiasters: 800 })).body;
    await request(h()).post('/stock/receive').set(A()).send({ itemId: it1.id, qty: 50 }).expect(201);
    // price override
    await request(h()).post('/sales').set(A()).send({ lines: [{ itemId: it1.id, qty: 1, overridePricePiasters: 900 }], cashPiasters: 900 }).expect(201);
    // discount above the 10% default (owner has discount_unlimited)
    const s2 = (await request(h()).post('/sales').set(A()).send({ lines: [{ itemId: it1.id, qty: 10 }], discountPiasters: 5000, cashPiasters: 5000 }).expect(201)).body;
    // void
    await request(h()).post(`/sales/${s2.number}/void`).set(A()).send({ reason: 'غلط' }).expect(201);
    // write-off
    await request(h()).post('/stock/write-off').set(A()).send({ itemId: it1.id, qty: 2, reason: 'تالف' }).expect(201);
    // drawer move
    await request(h()).post('/shift/drawer').set(A()).send({ kind: 'OUT', amountPiasters: 1000, reason: 'سلفة' }).expect(201);
    // item price change
    await request(h()).put(`/items/${it1.id}`).set(A()).send({ name: 'رز', pricePiasters: 1200, costPiasters: 800 }).expect(200);

    const all = (await request(h()).get('/audit').set(A()).expect(200)).body;
    const acts = all.map((r: any) => r.action);
    for (const a of ['price_override', 'discount_over', 'sale_void', 'stock_writeoff', 'drawer_out', 'item_price']) expect(acts).toContain(a);
    const voidRow = all.find((r: any) => r.action === 'sale_void');
    expect(voidRow.amountPiasters).toBe(5000);
    expect(voidRow.userName).toBeTruthy();
    const disc = all.find((r: any) => r.action === 'discount_over');
    expect(disc.amountPiasters).toBe(5000);
    // filter by action and by user
    const onlyVoid = (await request(h()).get('/audit?action=sale_void').set(A()).expect(200)).body;
    expect(onlyVoid.length).toBe(1);
    const me = voidRow.userId;
    const mine = (await request(h()).get(`/audit?userId=${me}`).set(A()).expect(200)).body;
    expect(mine.every((r: any) => r.userId === me)).toBe(true);
    // date filter that excludes everything
    const none = (await request(h()).get('/audit?from=2030-01-01&to=2030-01-02').set(A()).expect(200)).body;
    expect(none.length).toBe(0);
  });

  it('a min-stock edit is logged as item_edit, never item_price', async () => {
    const it2 = (await request(h()).post('/items').set(A()).send({ name: 'سكر', pricePiasters: 2000, costPiasters: 1500, minStock: 5 })).body;
    await request(h()).put(`/items/${it2.id}`).set(A()).send({ name: 'سكر', pricePiasters: 2000, costPiasters: 1500, minStock: 12 }).expect(200);
    const rows = await db.auditLog.findMany({ where: { action: 'item_edit', ref: String(it2.id) } });
    expect(rows.length).toBe(1);
    expect(rows[0].detail).toContain('الحد الأدنى من 5 لـ 12');
    expect(rows[0].userName).toBeTruthy();
    // same-price edit: no item_price row for this item
    expect(await db.auditLog.count({ where: { action: 'item_price', ref: String(it2.id) } })).toBe(0);
  });

  it('stopping and reactivating an item are each logged', async () => {
    const it3 = (await request(h()).post('/items').set(A()).send({ name: 'زيت', pricePiasters: 5000, costPiasters: 4000 })).body;
    await request(h()).put(`/items/${it3.id}`).set(A()).send({ name: 'زيت', pricePiasters: 5000, costPiasters: 4000, active: false }).expect(200);
    await request(h()).put(`/items/${it3.id}`).set(A()).send({ name: 'زيت', pricePiasters: 5000, costPiasters: 4000, active: true }).expect(200);
    const rows = await db.auditLog.findMany({ where: { action: 'item_edit', ref: String(it3.id) }, orderBy: { id: 'asc' } });
    expect(rows.length).toBe(2);
    expect(rows[0].detail).toContain('إيقاف الصنف');
    expect(rows[1].detail).toContain('تشغيل الصنف');
  });

  it('a failed login is recorded, and a non-owner cannot read the log', async () => {
    await request(h()).post('/auth/login').send({ username: 'admin', password: 'wrong-pass' }).expect(401);
    const all = (await request(h()).get('/audit?action=login_fail').set(A()).expect(200)).body;
    expect(all.length).toBeGreaterThanOrEqual(1);
    expect(all[0].userName).toBe('admin');
    // a cashier gets 403 on the log
    const c = (await request(h()).post('/users').set(A()).send({ username: 'kashir', password: 'pass1234567', fullName: 'كاشير', role: 'CASHIER' })).body;
    expect(c.id).toBeTruthy();
    const lc = await request(h()).post('/auth/login').send({ username: 'kashir', password: 'pass1234567' });
    const ct = lc.body.token;
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${ct}` }).send({ oldPassword: 'pass1234567', newPassword: 'cashier123' }).expect(201);
    await request(h()).get('/audit').set({ Authorization: `Bearer ${ct}` }).expect(403);
    // creating that user left a row too
    const uc = (await request(h()).get('/audit?action=user_create').set(A()).expect(200)).body;
    expect(uc.length).toBe(1);
  });
});
