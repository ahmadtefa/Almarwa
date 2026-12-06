import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * Tax is a setting with two halves: «مسجل في القيمة المضافة» decides whether it is
 * computed at all, and the rate says how much. The rate is kept while registration
 * is off, so turning it back on restores the same percentage without retyping it.
 */
describe('VAT registration (item 12, off by default)', () => {
  let app: INestApplication, db: PrismaService, tok = '', itemId = 0;
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}` });
  const today = () => new Date().toISOString().slice(0, 10);
  const sale = (piasters = 11400) =>
    request(h()).post('/sales').set(A()).send({ lines: [{ itemId, qty: 1 }], cashPiasters: piasters }).expect(201);
  const totals = async () => {
    const d = today();
    return (await request(h()).get(`/reports/by-day?from=${d}&to=${d}`).set(A()).expect(200)).body.totals;
  };

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "AuditLog","Sale","PartyEntry","Party","StockMove","Shift","Item","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    itemId = (await request(h()).post('/items').set(A()).send({ name: 'صنف الضريبة', pricePiasters: 11400 }).expect(201)).body.id;
    await request(h()).post('/stock/receive').set(A()).send({ itemId, qty: 50 }).expect(201);
    await request(h()).post('/shift/open').set(A()).send({ floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('the settings are validated, and a new shop is not registered', async () => {
    const st = (await request(h()).get('/settings').set(A()).expect(200)).body;
    expect(st.vatRegistered).toBe('0');
    expect(st.vatPct).toBe('0');
    for (const bad of [-1, 100, 2.5, 'كتير']) {
      const r = await request(h()).put('/settings').set(A()).send({ vatPct: bad as any });
      expect(r.status).toBe(400); expect(r.body.fix).toContain('0 إلى 99');
    }
    const wrong = await request(h()).put('/settings').set(A()).send({ vatRegistered: 'نعم' });
    expect(wrong.status).toBe(400); expect(wrong.body.fix).toContain('مسجل');
    await request(h()).put('/settings').set(A()).send({ vatPct: '14' }).expect(200);
  });

  it('not registered: a sale stores no tax, even with a rate saved', async () => {
    const s = await sale();
    expect(s.body.totalPiasters).toBe(11400);
    expect(s.body.vatPct).toBe(0);
    expect(s.body.vatPiasters).toBe(0);
    expect((await totals()).vatPiasters).toBe(0);
  });

  it('registered: the sale stores the split of its inclusive total, and a reprint keeps the rate at sale time', async () => {
    await request(h()).put('/settings').set(A()).send({ vatRegistered: '1' }).expect(200);
    // 114.00 inclusive at 14% → VAT is exactly 14.00
    const s = await sale();
    expect(s.body.totalPiasters).toBe(11400);
    expect(s.body.vatPct).toBe(14);
    expect(s.body.vatPiasters).toBe(1400);
    const got = (await request(h()).get(`/sales/${s.body.number}`).set(A()).expect(200)).body;
    expect(got.vatPct).toBe(14);
    expect(got.vatPiasters).toBe(1400);
    // the owner changes the rate later: the old receipt still shows 14%
    await request(h()).put('/settings').set(A()).send({ vatPct: '5' }).expect(200);
    const again = (await request(h()).get(`/sales/${s.body.number}`).set(A()).expect(200)).body;
    expect(again.vatPct).toBe(14);
    const s2 = await sale();
    expect(s2.body.vatPct).toBe(5);
    expect(s2.body.vatPiasters).toBe(Math.round((11400 * 5) / 105));
    // the report totals carry the tax inside the takings
    expect((await totals()).vatPiasters).toBe(1400 + Math.round((11400 * 5) / 105));
  });

  it('turned off again: no tax is stored, and the saved rate is still there for when it goes back on', async () => {
    await request(h()).put('/settings').set(A()).send({ vatRegistered: '0' }).expect(200);
    const s = await sale();
    expect(s.body.vatPct).toBe(0);
    expect(s.body.vatPiasters).toBe(0);
    // the percentage was not thrown away by turning registration off
    expect((await request(h()).get('/settings').set(A()).expect(200)).body.vatPct).toBe('5');
    await request(h()).put('/settings').set(A()).send({ vatRegistered: '1' }).expect(200);
    const back = await sale();
    expect(back.body.vatPct).toBe(5);
    await request(h()).put('/settings').set(A()).send({ vatRegistered: '0' }).expect(200);
  });
});
