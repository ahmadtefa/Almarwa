import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/** Loyalty is a trigger, not a discount: a number accumulates, a tier crossing raises one notification, a reset loses no sale. */
describe('loyalty and wholesale prices', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '', itemId = 0, wsItemId = 0, custId = 0;
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(auth()).send(body);
  const get = (url: string) => request(h).get(url).set(auth());

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "LoyaltyEvent","LoyaltyReset","SaleReturnLine","SaleReturn","SaleLine","Sale","Shift","StockMove","StockAlert","ItemUnit","Item","Category","PartyEntry","Party","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    tok = l.body.token;
    await post('/auth/change-password', { oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    itemId = (await post('/items', { name: 'شاي', barcode: '9001', pricePiasters: 1000, costPiasters: 600, wholesalePricePiasters: 800 })).body.id;
    wsItemId = (await post('/items', { name: 'سكر', barcode: '9002', pricePiasters: 2000, wholesalePricePiasters: 1500 })).body.id;
    await post('/stock/receive', { itemId, qty: 200 }).expect(201);
    await post('/stock/receive', { itemId: wsItemId, qty: 200 }).expect(201);
    custId = (await post('/parties', { name: 'مخبز الأمانة', phone: '01223456789', kind: 'CUSTOMER' })).body.id;
    await post('/shift/open', { floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  const sell = (body: any) => post('/sales', { cashPiasters: 1_000_000, ...body });

  it('the phone is stored in one shape whatever the cashier types', async () => {
    const s = await sell({ lines: [{ itemId, qty: 1 }], loyaltyPhone: '0101 234 5678' });
    expect(s.status).toBe(201);
    expect((await db.sale.findUnique({ where: { id: s.body.id } }))!.loyaltyPhone).toBe('01012345678');
  });

  it('a number that is not a mobile is refused with what to do', async () => {
    const r = await sell({ lines: [{ itemId, qty: 1 }], loyaltyPhone: '12345' });
    expect(r.status).toBe(400);
    expect(r.body.message).toContain('رقم التليفون غير صحيح');
  });

  it('a number that matches a customer ties the sale to him, without creating any customer for an unknown number', async () => {
    const before = await db.party.count();
    const s = await sell({ lines: [{ itemId, qty: 1 }], loyaltyPhone: '01223456789' });
    expect((await db.sale.findUnique({ where: { id: s.body.id } }))!.partyId).toBe(custId);
    const other = await sell({ lines: [{ itemId, qty: 1 }], loyaltyPhone: '01555666777' });
    expect((await db.sale.findUnique({ where: { id: other.body.id } }))!.partyId).toBeNull();
    expect(await db.party.count()).toBe(before);
  });

  it('a wholesale line uses the wholesale price, is recorded as wholesale, and never counts toward the loyalty total', async () => {
    const s = await sell({ lines: [{ itemId: wsItemId, qty: 2, priceList: 'WHOLESALE' }], loyaltyPhone: '01099988877' });
    expect(s.body.totalPiasters).toBe(3000); // 1500 x 2, not 2000 x 2
    const line = await db.saleLine.findFirst({ where: { saleId: s.body.id } });
    expect(line!.priceList).toBe('WHOLESALE');
    const sum = await get('/loyalty/phone/01099988877');
    expect(sum.body.totalPiasters).toBe(0);
  });

  it('crossing a tier raises one notification with the tier name, and a wholesale sale cannot cause it', async () => {
    await request(h).put('/loyalty/tiers').set(auth()).send({ tiers: [{ name: 'فضي', minPiasters: 5000 }, { name: 'ذهبي', minPiasters: 20000 }] }).expect(200);
    const s = await sell({ lines: [{ itemId, qty: 6 }], loyaltyPhone: '01111222333' }); // 6000 retail
    expect(s.status).toBe(201);
    const ev = await get('/loyalty/events');
    expect(ev.body.length).toBe(1);
    expect(ev.body[0]).toMatchObject({ phone: '01111222333', tierName: 'فضي' });
    // the same amount in wholesale would not have crossed anything
    const w = await sell({ lines: [{ itemId: wsItemId, qty: 10, priceList: 'WHOLESALE' }], loyaltyPhone: '01111999888' });
    expect(w.status).toBe(201);
    expect((await get('/loyalty/events')).body.length).toBe(1);
  });

  it('zeroing a customer counts only the accumulation: every sale and every balance stays exactly as it was', async () => {
    const before = await db.sale.count();
    const sum = await get('/loyalty/phone/01111222333');
    expect(sum.body.totalPiasters).toBe(6000);
    await post('/loyalty/reset', { phone: '01111222333' }).expect(201);
    const after = await get('/loyalty/phone/01111222333');
    expect(after.body.totalPiasters).toBe(0);
    expect(after.body.hasReset).toBe(true);
    expect(await db.sale.count()).toBe(before);
  });

  it('the customers list can be ordered by what they actually bought, and a customer reset uses his own number', async () => {
    await sell({ lines: [{ itemId, qty: 3 }], loyaltyPhone: '01223456789' }); // 3000 for مخبز الأمانة
    const rows = (await get('/parties?kind=CUSTOMER&sort=value')).body;
    expect(rows[0]).toMatchObject({ id: custId, purchasesPiasters: 4000 });
    const r = await post(`/parties/${custId}/reset-loyalty`, {});
    expect(r.status).toBe(201);
    expect(r.body.phone).toBe('01223456789');
  });

  it('the daily report splits retail from wholesale', async () => {
    const d = await get('/reports/by-day');
    expect(d.status).toBe(200);
    expect(d.body.totals.wholesalePiasters).toBeGreaterThan(0);
    expect(d.body.totals.retailPiasters).toBeGreaterThan(0);
  });
});
