import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

describe('bulk price edit, price log and the margin hint', () => {
  let app: INestApplication, tok = '', store = '';
  const h = () => app.getHttpServer();
  const A = (t = tok) => ({ Authorization: `Bearer ${t}` });
  let tea = 0, sugar = 0, oil = 0;
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    const db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "ItemPriceLog","Item","Category","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    await request(h()).post('/users').set(A()).send({ username: 'store', password: 'store12345', fullName: 'أمين', role: 'CASHIER', perms: ['items_edit', 'purchase'] }).expect(201);
    await db.user.updateMany({ data: { mustChangePassword: false } });
    store = (await request(h()).post('/auth/login').send({ username: 'store', password: 'store12345' })).body.token;
    const mk = async (name: string, price: number, cost: number) => (await request(h()).post('/items').set(A()).send({ name, pricePiasters: price, costPiasters: cost }).expect(201)).body.id;
    tea = await mk('شاي', 8500, 6000); sugar = await mk('سكر', 3200, 2800); oil = await mk('زيت', 12500, 10000);
  });
  afterAll(async () => { await app.close(); });

  it('preview changes nothing; commit applies +10% rounded to 50 piasters and logs who/when/old/new', async () => {
    const body = { ids: [tea, sugar], mode: 'PCT', value: 10, roundTo: 50 };
    const p = (await request(h()).post('/items/bulk-price').set(A()).send(body).expect(201)).body;
    expect(p.preview).toBe(true);
    expect(p.rows.map((x: any) => [x.oldPiasters, x.newPiasters])).toEqual([[3200, 3500], [8500, 9350]]);
    expect((await request(h()).get('/items').set(A()).expect(200)).body.find((i: any) => i.id === tea).pricePiasters).toBe(8500);
    const c = (await request(h()).post('/items/bulk-price').set(A()).send({ ...body, preview: false }).expect(201)).body;
    expect(c.count).toBe(2);
    const items = (await request(h()).get('/items').set(A()).expect(200)).body;
    expect(items.find((i: any) => i.id === tea).pricePiasters).toBe(9350);
    expect(items.find((i: any) => i.id === tea).priceChangedAt).toBeTruthy();
    expect(items.find((i: any) => i.id === oil).priceChangedAt).toBeNull();
    const log = (await request(h()).get(`/items/${tea}/price-log`).set(A()).expect(200)).body;
    expect(log).toHaveLength(1); expect(log[0]).toMatchObject({ oldPiasters: 8500, newPiasters: 9350, source: 'BULK', userId: 1 });
  });

  it('a single edit logs too; an edit that does not touch the price does not', async () => {
    await request(h()).put(`/items/${oil}`).set(A()).send({ name: 'زيت', pricePiasters: 13000 }).expect(200);
    await request(h()).put(`/items/${oil}`).set(A()).send({ name: 'زيت', pricePiasters: 13000, minStock: 3 }).expect(200);
    const log = (await request(h()).get(`/items/${oil}/price-log`).set(A()).expect(200)).body;
    expect(log).toHaveLength(1); expect(log[0]).toMatchObject({ oldPiasters: 12500, newPiasters: 13000, source: 'EDIT' });
  });

  it('margin mode needs the cost permission; a fixed amount works; a price that would go to zero is refused with the fix', async () => {
    const r = await request(h()).post('/items/bulk-price').set(A(store)).send({ ids: [tea], mode: 'MARGIN', value: 20 }).expect(403);
    expect(r.body.message).toMatch(/التكلفة/);
    const m = (await request(h()).post('/items/bulk-price').set(A()).send({ ids: [tea], mode: 'MARGIN', value: 25, roundTo: 50 }).expect(201)).body;
    expect(m.rows[0].newPiasters).toBe(8000); // 6000 / 0.75
    expect(m.rows[0].marginPct).toBe(25);
    const p = (await request(h()).post('/items/bulk-price').set(A(store)).send({ ids: [tea], mode: 'ADD', value: -500 }).expect(201)).body;
    expect(p.rows[0].newPiasters).toBe(8850); expect(p.rows[0].marginPct).toBeUndefined(); // no cost seen without the permission
    const z = await request(h()).post('/items/bulk-price').set(A()).send({ ids: [sugar], mode: 'ADD', value: -9999 }).expect(400);
    expect(z.body.message).toMatch(/سعر|صفر/);
    expect((await request(h()).post('/items/bulk-price').set(A()).send({ ids: [], mode: 'PCT', value: 5 }).expect(400)).body.message).toMatch(/علّم/);
  });

  it('a purchase that pushes cost up shows the margin hint to a user who may see cost, and hides it from one who may not', async () => {
    const line = { itemId: sugar, qty: 10, costPiasters: 3300 };
    const own = (await request(h()).post('/purchases').set(A()).send({ paidPiasters: 33000, paySource: 'OTHER', lines: [line] })).body;
    expect(own.marginHints).toHaveLength(1);
    expect(own.marginHints[0]).toMatchObject({ itemId: sugar, pricePiasters: 3500 });
    expect(own.marginHints[0].marginPct).toBeLessThan(10);
    expect(own.marginHints[0].suggestedPricePiasters).toBeGreaterThanOrEqual(3667);
    const other = (await request(h()).post('/purchases').set(A(store)).send({ paidPiasters: 33000, paySource: 'OTHER', lines: [line] })).body;
    expect(other.marginHints).toBeUndefined();
    expect(other.id).toBeTruthy();
  });

  it('a backup carries the price log, and a restore brings it back with the price dates', async () => {
    const db = app.get(PrismaService);
    const before = await db.itemPriceLog.count();
    expect(before).toBeGreaterThan(0);
    const f = (await request(h()).post('/backup/now').set(A()).expect(201)).body;
    await request(h()).post('/items/bulk-price').set(A()).send({ ids: [oil], mode: 'PCT', value: 5, preview: false }).expect(201);
    expect(await db.itemPriceLog.count()).toBe(before + 1);
    await request(h()).post('/backup/restore').set(A()).send({ file: f.file }).expect(201);
    expect(await db.itemPriceLog.count()).toBe(before);
    expect((await db.item.findFirst({ where: { id: tea } }))!.priceChangedAt).toBeInstanceOf(Date);
  });
});
