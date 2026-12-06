import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * «أقصى خصم للكاشير» is one setting with three shapes: no limit (the default for a
 * new shop), a percentage of the total before any discount, or a money amount on the
 * discount itself. A shop that had saved a percentage before the mode existed keeps
 * its percentage: turning the new default on must not loosen a ceiling already in use.
 */
describe('the cashier discount ceiling', () => {
  let app: INestApplication, db: PrismaService, h: any;
  let owner = '', cashier = '', itemId = 0;
  const A = (t: string) => ({ Authorization: `Bearer ${t}` });
  const login = async (u: string, p: string) => {
    const l = await request(h).post('/auth/login').send({ username: u, password: p }).expect(201);
    if (l.body.mustChangePassword) await request(h).post('/auth/change-password').set(A(l.body.token)).send({ oldPassword: p, newPassword: p + 'x' }).expect(201);
    return (await request(h).post('/auth/login').send({ username: u, password: p + (l.body.mustChangePassword ? 'x' : '') })).body.token as string;
  };
  // 100.00 a unit, so a discount reads directly as a percentage of the line
  const sell = (discountPiasters: number) =>
    request(h).post('/sales').set(A(cashier)).send({ lines: [{ itemId, qty: 1 }], discountPiasters, cashPiasters: 10000 - discountPiasters });
  const setCap = (body: Record<string, string>) => request(h).put('/settings').set(A(owner)).send(body).expect(200);

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "AuditLog","SaleReturnLine","SaleReturn","SaleLine","Sale","StockMove","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    owner = await login('admin', 'admin1234');
    await request(h).post('/users').set(A(owner)).send({ username: 'mona', password: 'cashier123', fullName: 'منى', role: 'CASHIER' }).expect(201);
    cashier = await login('mona', 'cashier123');
    itemId = (await request(h).post('/items').set(A(owner)).send({ name: 'زيت', pricePiasters: 10000, costPiasters: 8000 })).body.id;
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId, qty: 100 }).expect(201);
    await request(h).post('/shift/open').set(A(cashier)).send({ floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('a new shop has no limit: the cashier may discount as he likes', async () => {
    expect((await request(h).get('/settings').set(A(owner)).expect(200)).body.maxDiscountMode).toBe('NONE');
    const s = await sell(5000).expect(201);
    expect(s.body.discountPiasters).toBe(5000);
  });

  it('a percentage ceiling refuses what is above it and allows exactly it', async () => {
    await setCap({ maxDiscountMode: 'PCT', maxDiscountPct: '10' });
    const over = await sell(1100);
    expect(over.status).toBe(403);
    expect(over.body.message).toContain('المسموح');
    const atCap = await sell(1000).expect(201);
    expect(atCap.body.discountPiasters).toBe(1000);
  });

  it('a money ceiling refuses what is above it and allows exactly it', async () => {
    await setCap({ maxDiscountMode: 'AMOUNT', maxDiscountAmountPiasters: '500' });
    const over = await sell(600);
    expect(over.status).toBe(403);
    expect(over.body.message).toContain('5.00');
    const atCap = await sell(500).expect(201);
    expect(atCap.body.discountPiasters).toBe(500);
  });

  it('a shop that saved a percentage before the mode existed keeps its percentage', async () => {
    // an installation from before this setting: a rate, no mode row at all
    await setCap({ maxDiscountMode: 'PCT', maxDiscountPct: '10' });
    await db.setting.deleteMany({ where: { key: 'maxDiscountMode' } });
    expect((await request(h).get('/settings').set(A(owner)).expect(200)).body.maxDiscountMode).toBe('PCT');
    const over = await sell(1100);
    expect(over.status).toBe(403);
    await sell(1000).expect(201);
  });

  it('the ceiling is validated and the owner is not held by it', async () => {
    expect((await request(h).put('/settings').set(A(owner)).send({ maxDiscountMode: 'SOMETIMES' })).status).toBe(400);
    expect((await request(h).put('/settings').set(A(owner)).send({ maxDiscountAmountPiasters: '-5' })).status).toBe(400);
    await setCap({ maxDiscountMode: 'PCT', maxDiscountPct: '10' });
    // the owner holds «خصم بلا حد», so the ceiling never stops him
    await request(h).post('/shift/open').set(A(owner)).send({ floatPiasters: 0 }).expect(201);
    const s = await request(h).post('/sales').set(A(owner)).send({ lines: [{ itemId, qty: 1 }], discountPiasters: 5000, cashPiasters: 5000 }).expect(201);
    expect(s.body.discountPiasters).toBe(5000);
  });
});
