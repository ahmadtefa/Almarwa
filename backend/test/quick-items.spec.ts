import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

// شريط الأصناف السريعة في الكاشير: الأصناف اللي بتتباع أكتر تيجي الأول
describe('quick items pad', () => {
  let app: INestApplication, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const h = () => app.getHttpServer();
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    const db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
  });
  afterAll(async () => { await app.close(); });

  it('lists what the shop rings up most, and fills the rest from the catalogue', async () => {
    const mk = async (name: string, barcode: string, price: number) =>
      (await request(h()).post('/items').set(auth()).send({ name, barcode, pricePiasters: price }).expect(201)).body;
    const tea = await mk('شاي', '7001', 1000);
    const sugar = await mk('سكر', '7002', 500);
    const oil = await mk('زيت', '7003', 7000);
    for (const it of [tea, sugar, oil]) await request(h()).post('/stock/receive').set(auth()).send({ itemId: it.id, qty: 20 }).expect(201);
    await request(h()).post('/shift/open').set(auth()).send({ floatPiasters: 0 }).expect(201);
    const sell = (id: number, price: number) => request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: id, qty: 1 }], cashPiasters: price }).expect(201);
    await sell(tea.id, 1000);
    await sell(sugar.id, 500); await sell(sugar.id, 500); await sell(sugar.id, 500);

    const quick = (await request(h()).get('/items/quick?limit=3').set(auth()).expect(200)).body as any[];
    expect(quick.map((x) => x.name)).toEqual(['سكر', 'شاي', 'زيت']); // sold most, sold once, never sold
    expect(quick[0].pricePiasters).toBe(500); // the pad shows the price, so the row is the same shape the till adds
    expect(quick[0].id).toBe(sugar.id);
  });

  it('never returns more than the limit, and never an item that was switched off', async () => {
    const oil = (await request(h()).get('/items/barcode/7003').set(auth()).expect(200)).body;
    await request(h()).put(`/items/${oil.id}`).set(auth()).send({ name: 'زيت', barcode: '7003', pricePiasters: 7000, active: false }).expect(200);
    const quick = (await request(h()).get('/items/quick?limit=2').set(auth()).expect(200)).body as any[];
    expect(quick).toHaveLength(2);
    expect(quick.some((x) => x.id === oil.id)).toBe(false);
    const big = (await request(h()).get('/items/quick?limit=999').set(auth()).expect(200)).body as any[];
    expect(big.length).toBeLessThanOrEqual(24);
  });
});
