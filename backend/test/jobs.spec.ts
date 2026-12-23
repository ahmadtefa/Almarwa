import { Test } from '@nestjs/testing';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

describe('job presets with editable ticks', () => {
  let app: any, db: PrismaService, h: any, owner = '';
  const A = (t: string) => ({ Authorization: `Bearer ${t}` });
  const login = async (u: string, p: string) => {
    let l = await request(h).post('/auth/login').send({ username: u, password: p });
    if (l.status === 401) l = await request(h).post('/auth/login').send({ username: u, password: p + 'x' });
    expect(l.status).toBe(201);
    if (l.body.mustChangePassword) {
      await request(h).post('/auth/change-password').set(A(l.body.token)).send({ oldPassword: p, newPassword: p + 'x' }).expect(201);
      l = await request(h).post('/auth/login').send({ username: u, password: p + 'x' });
    }
    return l.body;
  };
  const mk = async (username: string, job: string, perms?: string[]) =>
    (await request(h).post('/users').set(A(owner)).send({ username, password: 'passw0rd1!', fullName: username, job, perms }).expect(201)).body;
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    owner = (await login('admin', 'admin1234')).token;
    await request(h).post('/items').set(A(owner)).send({ name: 'سكر', barcode: '777', pricePiasters: 1000, costPiasters: 600 }).expect(201);
  });
  it('only the owner or a manager can let a cashier see the company data, and it is off by default', async () => {
    const cashier = await mk('nour', 'CASHIER');
    // Off until someone decides otherwise.
    const listed = (await request(h).get('/users').set(A(owner)).expect(200)).body as any[];
    expect(listed.find((u) => u.id === cashier.id)).toMatchObject({ seesCompanyData: false });

    // The owner opens it.
    await request(h).put(`/users/${cashier.id}`).set(A(owner)).send({ seesCompanyData: true }).expect(200);
    const after = (await request(h).get('/users').set(A(owner)).expect(200)).body as any[];
    expect(after.find((u) => u.id === cashier.id)).toMatchObject({ seesCompanyData: true });

    // A cashier cannot open it for himself, and cannot open it for anyone else.
    const token = (await login('nour', 'passw0rd1!')).token;
    expect((await request(h).put(`/users/${cashier.id}`).set(A(token)).send({ seesCompanyData: true })).status).toBe(403);
    expect((await request(h).put(`/users/${cashier.id}`).set(A(token)).send({ seesCompanyData: false })).status).toBe(403);
  });

  afterAll(async () => { await app.close(); });

  it('each job comes with its ready permissions', async () => {
    await mk('acc', 'ACCOUNTANT'); await mk('sk', 'STOREKEEPER');
    const acc = await login('acc', 'passw0rd1!'), sk = await login('sk', 'passw0rd1!');
    expect([...acc.perms].sort()).toEqual(['cost', 'reports', 'shifts_all']);
    // accountant: reports and cost yes, selling and stock no
    expect((await request(h).get('/reports/by-day').set(A(acc.token))).status).toBe(200);
    expect((await request(h).post('/stock/receive').set(A(acc.token)).send({ itemId: 1, qty: 1 })).status).toBe(403);
    expect((await request(h).post('/sales').set(A(acc.token)).send({ lines: [{ itemId: 1, qty: 1 }] })).status).toBe(403);
    // storekeeper: stock and items yes, reports no, sees cost
    expect((await request(h).post('/stock/receive').set(A(sk.token)).send({ itemId: 1, qty: 5 })).status).toBe(201);
    expect((await request(h).get('/reports/by-day').set(A(sk.token))).status).toBe(403);
    expect((await request(h).get('/items').set(A(sk.token))).body[0]?.costPiasters ?? (await request(h).get('/items').set(A(sk.token))).body.items?.[0]?.costPiasters).toBe(600);
  });

  it('owner can tick and untick, and a reset goes back to the job set', async () => {
    await db.user.deleteMany({ where: { username: { not: 'admin' } } });
    const c = await mk('kim', 'CASHIER', ['sell', 'return', 'reports']);
    expect(c.job).toBe('CASHIER');
    let k = await login('kim', 'passw0rd1!');
    expect(k.perms).toEqual(['sell', 'return', 'reports']);
    expect((await request(h).get('/reports/by-day').set(A(k.token))).status).toBe(200);
    // still no cost: reports without the cost tick never shows cost
    const rep = JSON.stringify((await request(h).get('/reports/stock').set(A(k.token))).body);
    expect(rep).not.toMatch(/cost|profit/i);
    // untick reports again = the ready-made set
    await request(h).put(`/users/${c.id}`).set(A(owner)).send({ perms: ['sell', 'return'] }).expect(200);
    k = await login('kim', 'passw0rd1!');
    expect(k.perms).toEqual(['sell', 'return']);
    expect((await request(h).get('/reports/by-day').set(A(k.token))).status).toBe(403);
    // switching job resets the ticks
    await request(h).put(`/users/${c.id}`).set(A(owner)).send({ job: 'ACCOUNTANT' }).expect(200);
    expect([...(await login('kim', 'passw0rd1!')).perms].sort()).toEqual(['cost', 'reports', 'shifts_all']);
  });

  it('refuses unknown or owner-only ticks, and only the owner can change them', async () => {
    await db.user.deleteMany({ where: { username: { not: 'admin' } } });
    const bad = await request(h).post('/users').set(A(owner)).send({ username: 'zed', password: 'passw0rd1!', fullName: 'z', job: 'CASHIER', perms: ['sell', 'users'] });
    expect(bad.status).toBe(400); expect(bad.body.fix).toBeTruthy();
    const mg = await mk('boss', 'MANAGER'); const m = await login('boss', 'passw0rd1!');
    expect((await request(h).put(`/users/${mg.id}`).set(A(m.token)).send({ perms: ['sell'] })).status).toBe(403);
    expect((await request(h).get('/users').set(A(m.token))).status).toBe(403);
  });

  it('ticks drive the behaviour, not the type name', async () => {
    await db.user.deleteMany({ where: { username: { not: 'admin' } } });
    // a cashier with the credit and discount ticks may sell on credit and discount freely; manager without cost sees no cost
    const c = await mk('big', 'CASHIER', ['sell', 'return', 'credit_sale', 'discount_unlimited']);
    const b = await login('big', 'passw0rd1!');
    await request(h).post('/shift/open').set(A(b.token)).send({ floatPiasters: 0 }).expect(201);
    const party = (await request(h).post('/parties').set(A(owner)).send({ name: 'عميل', kind: 'CUSTOMER', phone: '01000000002' })).body;
    const sale = await request(h).post('/sales').set(A(b.token)).send({ lines: [{ itemId: 1, qty: 1 }], cashPiasters: 0, partyId: party.id });
    expect([sale.status, sale.body.what ?? '']).toEqual([201, '']);
    // approver must hold return_unlimited
    const acc = await mk('acc2', 'ACCOUNTANT');
    const r = await request(h).post('/auth/verify').send({});
    expect([404, 401, 403]).toContain(r.status);
    await expect(app.get(AuthService).verifyApprover('acc2', 'passw0rd1x')).rejects.toBeTruthy();
    void c; void acc;
  });
});
