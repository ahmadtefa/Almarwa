import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

describe('usual supplier on the item feeds the reorder list', () => {
  let app: INestApplication, tok = '', db: PrismaService;
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "PurchaseLine","Purchase","StockAlert","StockMove","SaleLine","Sale","PartyEntry","Shift","Item","Party","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    await request(h()).post('/shift/open').set(A()).send({ floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('the item remembers its supplier; a wrong one is refused; the alert shows that supplier ahead of the last purchase', async () => {
    const s1 = (await request(h()).post('/parties').set(A()).send({ name: 'مورد أ', kind: 'SUPPLIER' })).body;
    const s2 = (await request(h()).post('/parties').set(A()).send({ name: 'مورد ب', kind: 'SUPPLIER' })).body;
    const cust = (await request(h()).post('/parties').set(A()).send({ name: 'عميل', kind: 'CUSTOMER' })).body;
    const bad = await request(h()).post('/items').set(A()).send({ name: 'فول', pricePiasters: 300, supplierId: cust.id }).expect(404);
    expect(bad.body.message).toMatch(/مورد/);
    const beans = (await request(h()).post('/items').set(A()).send({ name: 'فول', pricePiasters: 300, costPiasters: 100, minStock: 5, supplierId: s1.id })).body;
    expect(beans.supplierId).toBe(s1.id);
    await request(h()).post('/stock/receive').set(A()).send({ itemId: beans.id, qty: 6 }).expect(201);
    await request(h()).post('/sales').set(A()).send({ lines: [{ itemId: beans.id, qty: 2 }] }).expect(201);
    const row = (await request(h()).get('/alerts').set(A()).expect(200)).body.rows[0];
    expect(row.supplierId).toBe(s1.id); expect(row.supplierName).toBe('مورد أ'); expect(row.suggestedQty).toBe(6);
    // moving the item to another supplier changes the list
    await request(h()).put(`/items/${beans.id}`).set(A()).send({ name: 'فول', pricePiasters: 300, supplierId: s2.id }).expect(200);
    expect((await request(h()).get('/alerts').set(A()).expect(200)).body.rows[0].supplierName).toBe('مورد ب');
  });

  it('a purchase from a supplier makes it the usual supplier of items that had none, and never overwrites one', async () => {
    const s1 = await db.party.findFirst({ where: { name: 'مورد أ' } });
    const free = (await request(h()).post('/items').set(A()).send({ name: 'عدس', pricePiasters: 900, costPiasters: 500 })).body;
    const set = await db.item.findFirst({ where: { name: 'فول' } });
    await request(h()).post('/purchases').set(A()).send({ supplierId: s1!.id, paidPiasters: 0, paySource: 'CREDIT', lines: [{ itemId: free.id, qty: 3, costPiasters: 500 }, { itemId: set!.id, qty: 3, costPiasters: 100 }] }).expect(201);
    expect((await db.item.findUnique({ where: { id: free.id } }))!.supplierId).toBe(s1!.id);
    expect((await db.item.findUnique({ where: { id: set!.id } }))!.supplierId).not.toBe(s1!.id);
  });
});
