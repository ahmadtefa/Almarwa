import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

describe('VAT (item 12, off by default: vatPct 0 = not registered)', () => {
  let app: INestApplication, db: PrismaService, tok = '', itemId = 0;
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}` });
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

  it('vatPct is validated and defaults to off', async () => {
    const st = (await request(h()).get('/settings').set(A()).expect(200)).body;
    expect(st.vatPct).toBe('0');
    for (const bad of [-1, 100, 2.5, 'كتير']) {
      const r = await request(h()).put('/settings').set(A()).send({ vatPct: bad as any });
      expect(r.status).toBe(400); expect(r.body.fix).toContain('0 إلى 99');
    }
    await request(h()).put('/settings').set(A()).send({ vatPct: '14' }).expect(200);
  });

  it('a sale stores the VAT split of its inclusive total; a reprint keeps the rate at sale time', async () => {
    // 114.00 inclusive at 14% → VAT is exactly 14.00
    const s = await request(h()).post('/sales').set(A()).send({ lines: [{ itemId, qty: 1 }], cashPiasters: 11400 }).expect(201);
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
    const s2 = await request(h()).post('/sales').set(A()).send({ lines: [{ itemId, qty: 1 }], cashPiasters: 11400 }).expect(201);
    expect(s2.body.vatPct).toBe(5);
    expect(s2.body.vatPiasters).toBe(Math.round((11400 * 5) / 105));
  });

  it('vatPct 0 stores nothing', async () => {
    await request(h()).put('/settings').set(A()).send({ vatPct: '0' }).expect(200);
    const s = await request(h()).post('/sales').set(A()).send({ lines: [{ itemId, qty: 1 }], cashPiasters: 11400 }).expect(201);
    expect(s.body.vatPct).toBe(0);
    expect(s.body.vatPiasters).toBe(0);
  });
});
