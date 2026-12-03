import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

// باركود قصير (٤ أو ٥ أرقام): بيتطبع بنفسه وعايزه يشتغل زي أي باركود
describe('short barcodes', () => {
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

  it('a 4-digit and a 5-digit barcode are saved and found at the till', async () => {
    const a = await request(h()).post('/items').set(auth()).send({ name: 'شيبسي صغير', barcode: '1234', pricePiasters: 500 }).expect(201);
    expect(a.body.barcode).toBe('1234');
    const b = await request(h()).post('/items').set(auth()).send({ name: 'بسكويت صغير', barcode: '12345', pricePiasters: 700 }).expect(201);
    expect(b.body.barcode).toBe('12345');
    expect((await request(h()).get('/items/barcode/1234').set(auth()).expect(200)).body.name).toBe('شيبسي صغير');
    expect((await request(h()).get('/items/barcode/12345').set(auth()).expect(200)).body.name).toBe('بسكويت صغير');
  });

  it('a short barcode still cannot be shared by two items, and an unknown short code says so', async () => {
    const dup = await request(h()).post('/items').set(auth()).send({ name: 'حاجة تانية', barcode: '1234', pricePiasters: 100 });
    expect(dup.status).toBe(400);
    expect(dup.body.fix).toContain('غيّر الباركود');
    const missing = await request(h()).get('/items/barcode/9999').set(auth());
    expect(missing.status).toBe(404);
    expect(missing.body.message).toContain('مش مسجل');
  });

  it('a 4-digit code sells at the till like any item', async () => {
    const item = (await request(h()).get('/items/barcode/1234').set(auth()).expect(200)).body;
    await request(h()).post('/stock/receive').set(auth()).send({ itemId: item.id, qty: 5 }).expect(201);
    await request(h()).post('/shift/open').set(auth()).send({ floatPiasters: 0 }).expect(201);
    const s = await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: item.id, qty: 1 }], cashPiasters: 500 }).expect(201);
    expect(s.body.totalPiasters).toBe(500);
    await request(h()).post('/shift/close').set(auth()).send({ countedPiasters: 500 }).expect(201);
  });
});
