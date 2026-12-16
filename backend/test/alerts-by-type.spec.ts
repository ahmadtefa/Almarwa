import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

// مركز التنبيهات: النواقص (صنف خلص) نوع، واللي وصل حد الطلب نوع تاني
describe('alerts split by type', () => {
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

  it('splits shortages from reorder points, and a shortage with no alert still shows', async () => {
    const mk = async (name: string, minStock: number) => (await request(h()).post('/items').set(auth()).send({ name, pricePiasters: 1000, minStock }).expect(201)).body;
    const low = await mk('سكر', 10);       // هستلم وأبيع، يفضل منه شوية -> حد الطلب
    const out = await mk('جبنة', 3);       // هستلم وأبيع الكل -> ناقص + تنبيه مفتوح
    const bare = await mk('لبن', 0);       // دخل وخلص من غير تنبيه (حد الطلب صفر)
    await mk('زيت', 0);                    // لسه ما دخلش المخزن: مش ناقص

    await request(h()).post('/stock/receive').set(auth()).send({ itemId: low.id, qty: 20 }).expect(201);
    await request(h()).post('/stock/receive').set(auth()).send({ itemId: out.id, qty: 4 }).expect(201);
    await request(h()).post('/stock/receive').set(auth()).send({ itemId: bare.id, qty: 2 }).expect(201);
    await request(h()).post('/shift/open').set(auth()).send({ floatPiasters: 0 }).expect(201);
    await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: low.id, qty: 12 }], cashPiasters: 12000 }).expect(201);
    await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: out.id, qty: 4 }], cashPiasters: 4000 }).expect(201);
    await request(h()).post('/sales').set(auth()).send({ lines: [{ itemId: bare.id, qty: 2 }], cashPiasters: 2000 }).expect(201);

    const r = await request(h()).get('/alerts').set(auth()).expect(200);
    expect(r.body.counts).toEqual({ out: 2, low: 1, installment: 0 });
    expect(r.body.count).toBe(3);
    const byName = new Map(r.body.rows.map((x: any) => [x.item.name, x]));
    expect((byName.get('سكر') as any).kind).toBe('LOW');
    expect((byName.get('سكر') as any).stock).toBe(8);
    expect((byName.get('جبنة') as any).kind).toBe('OUT');
    expect((byName.get('جبنة') as any).id).toBeGreaterThan(0);
    expect((byName.get('لبن') as any).kind).toBe('OUT');
    expect((byName.get('لبن') as any).id).toBeNull(); // مفيش تنبيه متسجل: بيتقفل بالاستلام
    expect((byName.get('لبن') as any).suggestedQty).toBe(1);
    expect(byName.has('زيت')).toBe(false); // صنف لسه ما دخلش المخزن مش ناقص
  });

  it('a bare shortage leaves the list once stock is received', async () => {
    const items = (await request(h()).get('/items?limit=1000').set(auth()).expect(200)).body;
    const milk = items.find((i: any) => i.name === 'لبن');
    await request(h()).post('/stock/receive').set(auth()).send({ itemId: milk.id, qty: 6 }).expect(201);
    const r = await request(h()).get('/alerts').set(auth()).expect(200);
    expect(r.body.counts).toEqual({ out: 1, low: 1, installment: 0 });
    expect(r.body.rows.some((x: any) => x.item.name === 'لبن')).toBe(false);
  });

  it('a reorder alert can still be dismissed with a reason, and history keeps it', async () => {
    const r = await request(h()).get('/alerts').set(auth()).expect(200);
    const sugar = r.body.rows.find((x: any) => x.item.name === 'سكر');
    await request(h()).post(`/alerts/${sugar.id}/dismiss`).set(auth()).send({}).expect(400);
    await request(h()).post(`/alerts/${sugar.id}/dismiss`).set(auth()).send({ reason: 'الصنف اتوقف' }).expect(201);
    const after = await request(h()).get('/alerts').set(auth()).expect(200);
    expect(after.body.counts).toEqual({ out: 1, low: 0, installment: 0 });
    const hist = await request(h()).get('/alerts/history').set(auth()).expect(200);
    expect(hist.body[0].item).toBe('سكر');
  });
});
