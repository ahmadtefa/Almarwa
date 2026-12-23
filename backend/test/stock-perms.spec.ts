import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * The three stock actions on a المخزون row are handed out one by one:
 * «استلام بدون فاتورة», «جرد المخزون», «إعدام بدون فاتورة».
 * None of them is implied by being a manager, and a user without one is refused by the server, not only by the screen.
 */
describe('stock actions carry three separate permissions', () => {
  let app: INestApplication, db: PrismaService, h: any, ownerTok = '', itemId = 0;
  const auth = (t: string) => ({ Authorization: `Bearer ${t}` });
  const post = (url: string, body: any, tok: string) => request(h).post(url).set(auth(tok)).send(body);

  const login = async (u: string, p: string) => {
    const r = await request(h).post('/auth/login').send({ username: u, password: p });
    return r.body.token as string;
  };
  const userWith = async (username: string, perms: string[]) => {
    await app.get(AuthService).createUser(username, 'pass123456', username, 'MANAGER' as any, undefined, perms as any);
    await db.user.updateMany({ where: { username }, data: { mustChangePassword: false } });
    return login(username, 'pass123456');
  };

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "StockMove","StockAlert","SaleLine","Sale","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    ownerTok = await login('admin', 'admin1234');
    // the shipped default has to be replaced once before anything else is allowed
    await request(h).post('/auth/change-password').set(auth(ownerTok)).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    itemId = (await post('/items', { name: 'شاي', barcode: '777', pricePiasters: 1000, minStock: 50 }, ownerTok)).body.id;
  });
  afterAll(async () => { await app.close(); });

  it('a manager with no stock tick cannot receive, and the refusal names the missing permission', async () => {
    const t = await userWith('mgr1', ['sell', 'reports']);
    const r = await post('/stock/receive', { itemId, qty: 5 }, t);
    expect(r.status).toBe(403);
    expect(r.body.message).toContain('استلام بدون فاتورة');
  });

  it('the receive tick alone opens receive and nothing else', async () => {
    const t = await userWith('mgr2', ['stock_receive']);
    await post('/stock/receive', { itemId, qty: 5 }, t).expect(201);
    expect((await post('/stock/count', { itemId, counted: 3 }, t)).status).toBe(403);
    expect((await post('/stock/write-off', { itemId, qty: 1, reason: 'تالف' }, t)).status).toBe(403);
  });

  it('the count tick alone opens the stocktake and nothing else', async () => {
    const t = await userWith('mgr3', ['stock_count']);
    await post('/stock/count', { itemId, counted: 4 }, t).expect(201);
    expect((await post('/stock/receive', { itemId, qty: 2 }, t)).status).toBe(403);
    expect((await post('/stock/write-off', { itemId, qty: 1, reason: 'تالف' }, t)).status).toBe(403);
  });

  it('the write-off tick alone opens write-off and nothing else', async () => {
    const t = await userWith('mgr4', ['stock_writeoff']);
    await post('/stock/write-off', { itemId, qty: 1, reason: 'تالف' }, t).expect(201);
    expect((await post('/stock/receive', { itemId, qty: 2 }, t)).status).toBe(403);
    expect((await post('/stock/count', { itemId, counted: 9 }, t)).status).toBe(403);
  });

  it('the owner can do all three without ticking anything', async () => {
    await post('/stock/receive', { itemId, qty: 10 }, ownerTok).expect(201);
    await post('/stock/count', { itemId, counted: 12 }, ownerTok).expect(201);
    await post('/stock/write-off', { itemId, qty: 1, reason: 'تالف' }, ownerTok).expect(201);
  });

  it('the low-stock list says which item already has an open alert, so the receive dialog can warn about it', async () => {
    await db.stockAlert.deleteMany({});
    await post('/stock/receive', { itemId, qty: 100 }, ownerTok).expect(201); // back above the minimum
    const none = await request(h).get('/stock/low').set(auth(ownerTok));
    expect(none.body.length).toBe(0);
    await post('/stock/write-off', { itemId, qty: 100, reason: 'تالف' }, ownerTok).expect(201); // below the minimum: an alert opens
    const low = await request(h).get('/stock/low').set(auth(ownerTok));
    expect(low.body.length).toBe(1);
    expect(low.body[0].alertOpen).toBe(true);
  });
});
