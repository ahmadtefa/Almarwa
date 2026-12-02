import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

describe('expiry dates (item 11, off by default: only items flagged «له تاريخ صلاحية»)', () => {
  let app: INestApplication, db: PrismaService, tok = '', itemId = 0, plainId = 0;
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}` });
  const inDays = (n: number) => { const d = new Date(); d.setDate(d.getDate() + n); return d.toISOString().slice(0, 10); };
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "AuditLog","StockBatch","Sale","PartyEntry","Party","StockMove","Shift","Item","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    itemId = (await request(h()).post('/items').set(A()).send({ name: 'لبن جهينة', pricePiasters: 2500, hasExpiry: true }).expect(201)).body.id;
    plainId = (await request(h()).post('/items').set(A()).send({ name: 'صابون', pricePiasters: 1500 }).expect(201)).body.id;
    await request(h()).post('/shift/open').set(A()).send({ floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('a flagged item refuses receive without a date, and a past date is refused with the fix', async () => {
    const noDate = await request(h()).post('/stock/receive').set(A()).send({ itemId, qty: 10 });
    expect(noDate.status).toBe(400); expect(noDate.body.what).toContain('تاريخ صلاحية'); expect(noDate.body.fix).toContain('اكتب تاريخ');
    const past = await request(h()).post('/stock/receive').set(A()).send({ itemId, qty: 10, expiryDate: '2020-01-01' });
    expect(past.status).toBe(400); expect(past.body.what).toContain('عدّى');
    // a plain item receives as before, no date needed
    await request(h()).post('/stock/receive').set(A()).send({ itemId: plainId, qty: 5 }).expect(201);
  });

  it('sales consume the earliest-expiring batch first (FEFO), and the report lists what is near expiry', async () => {
    await request(h()).post('/stock/receive').set(A()).send({ itemId, qty: 10, expiryDate: inDays(20) }).expect(201);
    await request(h()).post('/stock/receive').set(A()).send({ itemId, qty: 6, expiryDate: inDays(5) }).expect(201);
    // sell 8: the 6 of the near batch go first, then 2 of the later one
    await request(h()).post('/sales').set(A()).send({ lines: [{ itemId, qty: 8 }], cashPiasters: 20000 }).expect(201);
    const batches = await db.stockBatch.findMany({ where: { itemId }, orderBy: { expiry: 'asc' } });
    expect(batches.map(b => b.qty)).toEqual([0, 8]);
    // the report: within 7 days nothing left of the near batch; within 30 days the 8 remaining appear
    const r7 = (await request(h()).get('/stock/expiring?days=7').set(A()).expect(200)).body;
    expect(r7.length).toBe(0);
    const r30 = (await request(h()).get('/stock/expiring?days=30').set(A()).expect(200)).body;
    expect(r30.length).toBe(1);
    expect(r30[0]).toMatchObject({ itemId, name: 'لبن جهينة', qty: 8 });
    expect(r30[0].daysLeft).toBeGreaterThanOrEqual(19);
    // already-expired stock shows with negative daysLeft
    const old = await db.stockBatch.create({ data: { activityId: 1, itemId, expiry: new Date('2020-01-01'), qty: 3 } });
    const rOld = (await request(h()).get('/stock/expiring?days=30').set(A()).expect(200)).body;
    expect(rOld.find((x: any) => x.qty === 3).daysLeft).toBeLessThan(0);
    await db.stockBatch.delete({ where: { id: old.id } });
  });
});
