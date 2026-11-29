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
