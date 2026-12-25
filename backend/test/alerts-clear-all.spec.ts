import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

// «مسح الكل» في التنبيهات: القايمة تفضى بضغطة، والمسح مايرجعش مع تحديث،
// والتنبيه بيرجع بس لما حالته تتغيّر.
describe('alerts: clear all', () => {
  let app: INestApplication, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const h = () => app.getHttpServer();
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    await app.get(PrismaService).$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
  });
  afterAll(async () => { await app.close(); });

  it('المسح بيفضّي القايمة، والقراءة تاني بعد كده مابترجّعش حاجة (مش بيرجع مع تحديث)', async () => {
    const mk = async (name: string, minStock: number) => (await request(h()).post('/items').set(auth()).send({ name, pricePiasters: 1000, minStock }).expect(201)).body;
    const sugar = await mk('سكر', 10);
    const cheese = await mk('جبنة', 3);
    await request(h()).post('/stock/receive').set(auth()).send({ itemId: sugar.id, qty: 20 }).expect(201);
    await request(h()).post('/stock/receive').set(auth()).send({ itemId: cheese.id, qty: 4 }).expect(201);
    await request(h()).post('/shift/open').set(auth()).send({ floatPiasters: 0 }).expect(201);
    await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: sugar.id, qty: 12 }], cashPiasters: 12000 }).expect(201);
    await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: cheese.id, qty: 4 }], cashPiasters: 4000 }).expect(201);

    const before = await request(h()).get('/alerts').set(auth()).expect(200);
    expect(before.body.count).toBe(2);

    const cleared = await request(h()).post('/alerts/clear').set(auth()).send({}).expect(201);
    expect(cleared.body.cleared).toBe(2);

    // القراءة تاني (زي أي تحديث أو إعادة فتح): مفيش حاجة رجعت
    const after = await request(h()).get('/alerts').set(auth()).expect(200);
    expect(after.body.count).toBe(0);
    expect(after.body.rows).toEqual([]);
    expect(after.body.counts).toEqual({ out: 0, low: 0, installment: 0 });

    // والمسح تاني وهو فاضي: مابيغلطش ومابيرجّعش حاجة
    const again = await request(h()).post('/alerts/clear').set(auth()).send({}).expect(201);
    expect(again.body.cleared).toBe(0);
  });

  it('التنبيه بيرجع لما حالته تتغيّر: الصنف اتعمّر ونقص تاني', async () => {
    const items = (await request(h()).get('/items?limit=1000').set(auth()).expect(200)).body;
    const sugar = items.find((i: any) => i.name === 'سكر');
    // تعمير: الصنف خرج من التنبيهات خالص
    await request(h()).post('/stock/receive').set(auth()).send({ itemId: sugar.id, qty: 50 }).expect(201);
    let r = await request(h()).get('/alerts').set(auth()).expect(200);
    expect(r.body.rows.some((x: any) => x.item?.name === 'سكر')).toBe(false);
    // ونقص تاني لحد ما يعدّي حد الطلب (58 - 50 = 8 من حد 10): التنبيه يرجع يظهر
    await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: sugar.id, qty: 50 }], cashPiasters: 50000 }).expect(201);
    r = await request(h()).get('/alerts').set(auth()).expect(200);
    const sugarRow = r.body.rows.find((x: any) => x.item?.name === 'سكر');
    expect(sugarRow).toBeTruthy();
    expect(sugarRow.kind).toBe('LOW');
  });

  it('المسح مابيلمسش البيانات: الصنف رصيده زي ما هو بعد المسح', async () => {
    const items = (await request(h()).get('/items?limit=1000').set(auth()).expect(200)).body;
    const sugar = items.find((i: any) => i.name === 'سكر');
    const stockBefore = sugar.stock;
    await request(h()).post('/alerts/clear').set(auth()).send({}).expect(201);
    const after = (await request(h()).get('/items?limit=1000').set(auth()).expect(200)).body.find((i: any) => i.name === 'سكر');
    expect(after.stock).toBe(stockBefore);
  });
});
