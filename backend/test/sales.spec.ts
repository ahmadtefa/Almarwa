import { BackupService } from '../src/backup/backup.service';
import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

describe('Almarwa lite backend', () => {
  let app: INestApplication, db: PrismaService, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "StockMove","SaleLine","Sale","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const h = app.getHttpServer();
    const l = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    expect(l.body.mustChangePassword).toBe(true);
    const blocked = await request(h).get('/items').set({ Authorization: `Bearer ${l.body.token}` });
    expect(blocked.status).toBe(403); expect(blocked.body.fix).toContain('كلمة');
    await request(h).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` })
      .send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
  });
  afterAll(async () => { await app.close(); });

  it('rejects sale without open shift with a fix hint', async () => {
    const r = await request(app.getHttpServer()).post('/sales').set(auth()).send({ lines: [{ itemId: 1, qty: 1 }] });
    expect(r.status).toBe(400); expect(r.body.fix).toContain('وردية');
  });
  it('full cycle: item, receive, shift, sale, over-stock reject, return, close', async () => {
    const h = app.getHttpServer();
    const item = (await request(h).post('/items').set(auth()).send({ name: 'شاي', barcode: '111', pricePiasters: 1000, costPiasters: 700 })).body;
    await request(h).post('/stock/receive').set(auth()).send({ itemId: item.id, qty: 5 }).expect(201);
    await request(h).post('/shift/open').set(auth()).send({ floatPiasters: 5000 }).expect(201);
    const over = await request(h).post('/sales').set(auth()).send({ lines: [{ itemId: item.id, qty: 6 }] });
    expect(over.status).toBe(400); expect(over.body.what).toContain('شاي');
    const s = await request(h).post('/sales').set(auth()).send({ lines: [{ itemId: item.id, qty: 2 }], cashPiasters: 2500 });
    expect(s.status).toBe(201); expect(s.body.number).toBe(1); expect(s.body.changePiasters).toBe(500);
    // the invoice screen reads المدفوع from the detail call: total 2000, nothing on credit
    const detail = await request(h).get('/sales/1').set(auth());
    expect(detail.status).toBe(200); expect(detail.body.paidPiasters).toBe(2000);
    expect((await db.item.findUnique({ where: { id: item.id } }))!.stock).toBe(3);
    await request(h).post('/sales/1/return').set(auth()).expect(201);
    await request(h).post('/sales/1/return').set(auth()).expect(400);
    expect((await db.item.findUnique({ where: { id: item.id } }))!.stock).toBe(5);
    const c = await request(h).post('/shift/close').set(auth()).send({ countedPiasters: 5000 }); // 5000 float + 2000 net cash kept - 2000 cash refunded
    expect(c.body.expectedPiasters).toBe(5000); expect(c.body.differencePiasters).toBe(0);
  });
  it('a credit sale for a customer with no phone is refused, because the phone is the customer', async () => {
    const h = app.getHttpServer();
    await request(h).post('/shift/open').set(auth()).send({ floatPiasters: 0 });
    const item = (await request(h).post('/items').set(auth()).send({ name: 'سكر', pricePiasters: 700 })).body;
    await request(h).post('/stock/receive').set(auth()).send({ itemId: item.id, qty: 3 });
    const noPhone = (await request(h).post('/parties').set(auth()).send({ name: 'من غير رقم', kind: 'CUSTOMER' })).body;
    const r = await request(h).post('/sales').set(auth()).send({ lines: [{ itemId: item.id, qty: 1 }], cashPiasters: 0, partyId: noPhone.id });
    expect(r.status).toBe(400);
    expect(r.body.message).toContain('رقم تليفون');
  });

  it('invoice detail: paidPiasters = total - credit on a part-paid sale', async () => {
    const h = app.getHttpServer();
    await request(h).post('/shift/open').set(auth()).send({ floatPiasters: 0 });
    const item = (await request(h).post('/items').set(auth()).send({ name: 'زيت', pricePiasters: 1000 })).body;
    await request(h).post('/stock/receive').set(auth()).send({ itemId: item.id, qty: 5 });
    const cust = (await request(h).post('/parties').set(auth()).send({ name: 'عميل آجل', kind: 'CUSTOMER', phone: '01000000001' })).body;
    const s = await request(h).post('/sales').set(auth()).send({ lines: [{ itemId: item.id, qty: 2 }], cashPiasters: 500, partyId: cust.id });
    expect(s.status).toBe(201); expect(s.body.creditPiasters).toBe(1500);
    const d = await request(h).get(`/sales/${s.body.number}`).set(auth());
    expect(d.body.totalPiasters).toBe(2000); expect(d.body.paidPiasters).toBe(500);
  });
  it('concurrent sales never oversell and numbers are gapless', async () => {
    const h = app.getHttpServer();
    await request(h).post('/shift/open').set(auth()).send({ floatPiasters: 0 });
    const item = (await request(h).post('/items').set(auth()).send({ name: 'سكر', pricePiasters: 500 })).body;
    await request(h).post('/stock/receive').set(auth()).send({ itemId: item.id, qty: 10 });
    const rs = await Promise.all(Array.from({ length: 20 }, () =>
      request(h).post('/sales').set(auth()).send({ lines: [{ itemId: item.id, qty: 1 }] })));
    expect(rs.filter(r => r.status === 201).length).toBe(10);
    expect((await db.item.findUnique({ where: { id: item.id } }))!.stock).toBe(0);
    const nums = (await db.sale.findMany({ select: { number: true }, orderBy: { number: 'asc' } })).map(x => x.number);
    nums.forEach((n, i) => expect(n).toBe(i + 1));
  });
});

describe('settings, backup', () => {
  let app: INestApplication, db: PrismaService, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    process.env.BACKUP_DIR = require('node:fs').mkdtempSync('/tmp/almarwa-bk-');
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "StockMove","SaleLine","Sale","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(app.getHttpServer()).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
  });
  afterAll(async () => { await app.close(); });

  it('settings: defaults, update, validation', async () => {
    const h = app.getHttpServer();
    expect((await request(h).get('/settings').set(auth())).body.shopName).toBe('المحل');
    await request(h).put('/settings').set(auth()).send({ shopName: 'بقالة النور', maxDiscountPct: '5' }).expect(200);
    expect((await request(h).get('/settings').set(auth())).body.shopName).toBe('بقالة النور');
    const bad = await request(h).put('/settings').set(auth()).send({ maxDiscountPct: '500' });
    expect(bad.status).toBe(400); expect(bad.body.fix).toContain('100');
  });

  it('backup then restore returns exact state; keeps last 7', async () => {
    const h = app.getHttpServer();
    const item = (await request(h).post('/items').set(auth()).send({ name: 'لبن', pricePiasters: 2000 })).body;
    await request(h).post('/stock/receive').set(auth()).send({ itemId: item.id, qty: 7 });
    const b = await request(h).post('/backup/now').set(auth()).expect(201);
    expect(b.body.rows.Item).toBe(1);
    await request(h).post('/stock/write-off').set(auth()).send({ itemId: item.id, qty: 7, reason: 'تالف' }).expect(201);
    await request(h).post('/shift/open').set(auth()).send({ floatPiasters: 0 }).expect(201);
    const blocked = await request(h).post('/backup/restore').set(auth()).send({ file: b.body.file });
    expect(blocked.status).toBe(409); expect(blocked.body.fix).toContain('اقفل الوردية');
    await request(h).post('/shift/close').set(auth()).send({ countedPiasters: 0 }).expect(201);
    await request(h).post('/backup/restore').set(auth()).send({ file: b.body.file }).expect(201);
    expect((await db.item.findUnique({ where: { id: item.id } }))!.stock).toBe(7);
    // sequences continue after restore
    const i2 = (await request(h).post('/items').set(auth()).send({ name: 'جبنة', pricePiasters: 100 })).body;
    expect(i2.id).toBeGreaterThan(item.id);
    for (let k = 0; k < 9; k++) { await new Promise(r => setTimeout(r, 15)); await request(h).post('/backup/now').set(auth()).expect(201); }
    expect((await request(h).get('/backup').set(auth())).body.length).toBe(7);
    // daily automatic copy: made once per day, kept apart from manual copies, corrupt files are refused without touching data
    const svc = app.get(BackupService);
    await svc.autoIfDue(); await svc.autoIfDue();
    const all = (await request(h).get('/backup').set(auth())).body;
    expect(all.filter((f: any) => f.auto).length).toBe(1);
    expect(all.filter((f: any) => !f.auto).length).toBe(7);
    const st = (await request(h).get('/backup/status').set(auth())).body; expect(st.folder).toBeTruthy(); expect(st.keep).toBe(7);
    const { writeFileSync } = require('node:fs'), { join } = require('node:path');
    writeFileSync(join(svc.dir(), 'almarwa-2020-01-01T00-00-00-000Z.json.gz'), 'not a backup');
    const bad = await request(h).post('/backup/restore').set(auth()).send({ file: 'almarwa-2020-01-01T00-00-00-000Z.json.gz' });
    expect(bad.status).toBe(400); expect(bad.body.fix).toContain('نسخة تانية');
    expect((await db.item.findMany()).length).toBeGreaterThan(0);
  });

});

describe('categories and weight items', () => {
  let app: INestApplication, db: PrismaService, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "StockMove","SaleLine","Sale","Shift","Item","Category","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(app.getHttpServer()).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
  });
  afterAll(async () => { await app.close(); });

  it('category filter, duplicate rejected, delete keeps items', async () => {
    const h = app.getHttpServer();
    const c = (await request(h).post('/categories').set(auth()).send({ name: 'خضار' })).body;
    expect((await request(h).post('/categories').set(auth()).send({ name: 'خضار' })).status).toBe(400);
    await request(h).post('/items').set(auth()).send({ name: 'طماطم', pricePiasters: 1000, categoryId: c.id, unitType: 'WEIGHT' });
    await request(h).post('/items').set(auth()).send({ name: 'علبة', pricePiasters: 500 });
    expect((await request(h).get(`/items?categoryId=${c.id}`).set(auth())).body.length).toBe(1);
    await request(h).delete(`/categories/${c.id}`).set(auth()).expect(200);
    expect((await request(h).get('/items').set(auth())).body.length).toBe(2);
  });

  it('weight item: price per kg, quantity in grams, stock and profit', async () => {
    const h = app.getHttpServer();
    const it = (await request(h).post('/items').set(auth()).send({ name: 'جبنة رومي', pricePiasters: 20000, costPiasters: 15000, unitType: 'WEIGHT' })).body;
    expect(it.unit).toBe('كجم');
    await request(h).post('/stock/receive').set(auth()).send({ itemId: it.id, qty: 5000 }).expect(201);
    await request(h).post('/shift/open').set(auth()).send({ floatPiasters: 0 });
    const s = await request(h).post('/sales').set(auth()).send({ lines: [{ itemId: it.id, qty: 250 }] });
    expect(s.status).toBe(201);
    expect(s.body.totalPiasters).toBe(5000);   // 0.250 kg x 200.00 = 50.00
    expect((await db.item.findUnique({ where: { id: it.id } }))!.stock).toBe(4750);
    const over = await request(h).post('/sales').set(auth()).send({ lines: [{ itemId: it.id, qty: 5000 }] });
    expect(over.status).toBe(400);
    const rep = (await request(h).get('/reports/daily').set(auth())).body;
    expect(rep.profitEstimatePiasters).toBe(1250); // 0.25 x (200-150) = 12.50
    expect((await request(h).get('/reports/stock-value').set(auth())).body.stockValueAtCostPiasters).toBe(71250); // 4.75 x 150
  });
});
