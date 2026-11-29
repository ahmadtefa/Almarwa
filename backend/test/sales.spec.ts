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
    expect((await db.item.findUnique({ where: { id: item.id } }))!.stock).toBe(3);
    await request(h).post('/sales/1/return').set(auth()).expect(201);
    await request(h).post('/sales/1/return').set(auth()).expect(400);
    expect((await db.item.findUnique({ where: { id: item.id } }))!.stock).toBe(5);
    const c = await request(h).post('/shift/close').set(auth()).send({ countedPiasters: 7000 });
    expect(c.body.expectedPiasters).toBe(7000); expect(c.body.differencePiasters).toBe(0);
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

describe('settings, backup, licence', () => {
  let app: INestApplication, db: PrismaService, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    process.env.BACKUP_DIR = require('node:fs').mkdtempSync('/tmp/almarwa-bk-');
    const { generateKeyPairSync, sign } = require('node:crypto');
    const kp = generateKeyPairSync('ed25519');
    process.env.LICENSE_PUBLIC_KEY = kp.publicKey.export({ type: 'spki', format: 'pem' });
    (global as any).signLic = (m: string, exp: string, seats: number) => {
      const p = Buffer.from(JSON.stringify({ m, exp, seats })).toString('base64url');
      return `${p}.${sign(null, Buffer.from(p), kp.privateKey).toString('base64url')}`;
    };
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

  it('backup then restore returns exact state; keeps last 3', async () => {
    const h = app.getHttpServer();
    const item = (await request(h).post('/items').set(auth()).send({ name: 'لبن', pricePiasters: 2000 })).body;
    await request(h).post('/stock/receive').set(auth()).send({ itemId: item.id, qty: 7 });
    const b = await request(h).post('/backup/now').set(auth()).expect(201);
    expect(b.body.rows.Item).toBe(1);
    await request(h).post('/stock/write-off').set(auth()).send({ itemId: item.id, qty: 7, reason: 'تالف' }).expect(201);
    await request(h).post('/backup/restore').set(auth()).send({ file: b.body.file }).expect(201);
    expect((await db.item.findUnique({ where: { id: item.id } }))!.stock).toBe(7);
    // sequences continue after restore
    const i2 = (await request(h).post('/items').set(auth()).send({ name: 'جبنة', pricePiasters: 100 })).body;
    expect(i2.id).toBeGreaterThan(item.id);
    for (let k = 0; k < 4; k++) { await new Promise(r => setTimeout(r, 15)); await request(h).post('/backup/now').set(auth()).expect(201); }
    expect((await request(h).get('/backup').set(auth())).body.length).toBe(3);
  });

  it('licence: trial, wrong machine, expired code, valid code, expired = read-only', async () => {
    const h = app.getHttpServer();
    const st = (await request(h).get('/license').set(auth())).body;
    expect(st.mode).toBe('trial'); expect(st.daysLeft).toBeGreaterThan(13);
    const future = new Date(Date.now() + 30 * 86400000).toISOString();
    const other = await request(h).post('/license/activate').set(auth()).send({ code: (global as any).signLic('AAAA-BBBB-CCCC-DDDD', future, 3) });
    expect(other.status).toBe(400); expect(other.body.what).toContain('جهاز تاني');
    const old = await request(h).post('/license/activate').set(auth()).send({ code: (global as any).signLic(st.machineId, '2020-01-01T00:00:00Z', 3) });
    expect(old.body.what).toContain('منتهي');
    const forged = await request(h).post('/license/activate').set(auth()).send({ code: (global as any).signLic(st.machineId, future, 3).replace(/.$/, 'A') + 'x' });
    expect(forged.status).toBe(400);
    const ok = await request(h).post('/license/activate').set(auth()).send({ code: (global as any).signLic(st.machineId, future, 3) });
    expect(ok.body.mode).toBe('licensed'); expect(ok.body.seats).toBe(3);
    // expire the trial and drop the licence: writes blocked with fix-it, reads work
    await db.setting.deleteMany({ where: { key: 'licenseCode' } });
    await db.setting.update({ where: { key: 'trialStart' }, data: { value: '2020-01-01T00:00:00.000Z' } });
    await request(h).get('/license').set(auth());
    const r = await request(h).post('/items').set(auth()).send({ name: 'x', pricePiasters: 1 });
    expect(r.status).toBe(402); expect(r.body.fix).toContain('الترخيص');
    expect((await request(h).get('/items').set(auth())).status).toBe(200);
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
