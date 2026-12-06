import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

// الباركود الفريد لكل شركة: مش بس عند الإضافة، وكمان عند التعديل والاستيراد،
// والرسالة مفهومة بدل خطأ قاعدة البيانات.
describe('one barcode per activity', () => {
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

  it('editing an item to a barcode another item carries is refused with the same words', async () => {
    const a = await request(h()).post('/items').set(auth()).send({ name: 'صنف أول', barcode: '7001', pricePiasters: 500 }).expect(201);
    const b = await request(h()).post('/items').set(auth()).send({ name: 'صنف تاني', barcode: '7002', pricePiasters: 600 }).expect(201);
    const clash = await request(h()).put(`/items/${b.body.id}`).set(auth()).send({ name: 'صنف تاني', barcode: '7001', pricePiasters: 600 });
    expect(clash.status).toBe(400);
    expect(clash.body.fix).toContain('غيّر الباركود');
    // the same barcode on the same item is not a clash with itself
    const same = await request(h()).put(`/items/${a.body.id}`).set(auth()).send({ name: 'صنف أول', barcode: '7001', pricePiasters: 500 });
    expect(same.status).toBe(200);
  });

  it('editing an item to a barcode one of its own units carries is refused too', async () => {
    const it = await request(h()).post('/items').set(auth()).send({ name: 'صنف بكرتونة', barcode: '7100', pricePiasters: 900 }).expect(201);
    await request(h()).put(`/items/${it.body.id}/units`).set(auth()).send({ units: [{ name: 'كرتونة', factor: 12, pricePiasters: 9000, barcode: '7101' }] }).expect(200);
    const clash = await request(h()).put(`/items/${it.body.id}`).set(auth()).send({ name: 'صنف بكرتونة', barcode: '7101', pricePiasters: 900 });
    expect(clash.status).toBe(400);
  });

  it('checks the barcode it will store, so a padded one cannot slip past and collide', async () => {
    await request(h()).post('/items').set(auth()).send({ name: 'صنف بمسافة', barcode: '7200', pricePiasters: 700 }).expect(201);
    const other = await request(h()).post('/items').set(auth()).send({ name: 'صنف تالت', barcode: '7300', pricePiasters: 800 }).expect(201);
    // ' 7200 ' is the same barcode as 7200 once stored: refused here, in words,
    // instead of failing on the database rule after the check said it was free.
    const clash = await request(h()).put(`/items/${other.body.id}`).set(auth()).send({ name: 'صنف تالت', barcode: ' 7200 ', pricePiasters: 800 });
    expect(clash.status).toBe(400);
    expect(clash.body.fix).toContain('غيّر الباركود');
  });

  it('an edit that does not mention the barcode keeps it', async () => {
    const it = await request(h()).post('/items').set(auth()).send({ name: 'صنف بباركود', barcode: '7300', pricePiasters: 300 }).expect(201);
    const after = await request(h()).put(`/items/${it.body.id}`).set(auth()).send({ name: 'صنف بباركود', pricePiasters: 350 }).expect(200);
    expect(after.body.barcode).toBe('7300');
    expect((await request(h()).get('/items/barcode/7300').set(auth()).expect(200)).body.name).toBe('صنف بباركود');
  });

  it('an import row whose barcode sits on a stopped item is an error row, not a crash', async () => {
    const stopped = await request(h()).post('/items').set(auth()).send({ name: 'صنف موقوف', barcode: '7200', pricePiasters: 300 }).expect(201);
    await request(h()).put(`/items/${stopped.body.id}`).set(auth()).send({ name: 'صنف موقوف', pricePiasters: 300, active: false }).expect(200);
    const csv = 'الاسم,الباركود,سعر البيع\nصنف جديد,7200,400\n';
    const preview = await request(h()).post('/items/import/preview').set(auth()).send({ csv }).expect(201);
    expect(preview.body.rows[0].status).toBe('ERROR');
    expect(preview.body.rows[0].error).toContain('الباركود مستخدم لصنف تاني');
    const commit = await request(h()).post('/items/import/commit').set(auth()).send({ csv });
    expect(commit.status).toBe(400);
  });
});
