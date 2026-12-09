import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * The day's receipts as the returns screen shows them: each row says what is still returnable, a receipt that came
 * back in full is not offered again, and a pick the cashier has not saved yet changes nothing.
 */
describe('what each receipt in the returns list still has on it', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '', itemId = 0, weightId = 0;
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(auth()).send(body);
  const get = (url: string) => request(h).get(url).set(auth());
  const list = async () => (await get('/sales/for-return')).body as any[];
  const rowOf = async (number: number) => (await list()).find((r) => r.number === number);
  const sell = async (qty = 1, id = 0) => (await post('/sales', { lines: [{ itemId: id || itemId, qty }], cashPiasters: 100000 })).body;
  const back = async (number: number, qty: number, id = 0) => {
    const full = await get(`/sales/${number}`);
    return post(`/sales/${number}/return`, { lines: [{ saleLineId: full.body.lines[0].id, qty }], reason: 'عيب', method: 'CASH' });
  };

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "KayanOp","KayanReturn","KayanCount","KayanItem","KayanSale","LoyaltyEvent","LoyaltyReset","SaleReturnLine","SaleReturn","SaleLine","Sale","Shift","StockMove","StockAlert","ItemUnit","Item","Category","PartyEntry","Party","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    await post('/auth/change-password', { oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    itemId = (await post('/items', { name: 'شاي', barcode: '7001', pricePiasters: 500, costPiasters: 300 })).body.id;
    weightId = (await post('/items', { name: 'جبنة', barcode: '7002', pricePiasters: 20000, costPiasters: 15000, unitType: 'WEIGHT' })).body.id;
    await post('/stock/receive', { itemId, qty: 500 }).expect(201);
    await post('/stock/receive', { itemId: weightId, qty: 10000 }).expect(201);
    await post('/shift/open', { floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('a receipt nobody returned anything on says how much is still on it', async () => {
    const s = await sell(3);
    expect(await rowOf(s.number)).toMatchObject({ remainingQty: 3, fullyReturned: false, returned: false, lineCount: 1 });
  });

  it('a part returned leaves the rest on the row; all of it returned closes the row', async () => {
    const s = await sell(3);
    await back(s.number, 1).then((r) => expect(r.status).toBe(201));
    expect(await rowOf(s.number)).toMatchObject({ remainingQty: 2, fullyReturned: false, returned: true });
    await back(s.number, 2).then((r) => expect(r.status).toBe(201));
    expect(await rowOf(s.number)).toMatchObject({ remainingQty: 0, fullyReturned: true });
  });

  it('a pick the cashier did not save changes nothing: only a saved return takes from the row', async () => {
    const s = await sell(2);
    // the screen asks for more than the receipt holds: the till refuses it and nothing is written
    const tooMuch = await back(s.number, 5);
    expect(tooMuch.status).toBe(400);
    expect(await rowOf(s.number)).toMatchObject({ remainingQty: 2, fullyReturned: false, returned: false });
  });

  it('a weighed line is finished when what is left cannot be weighed: 2.500 - 1.000 - 1.499 is nothing', async () => {
    const s = await sell(2500, weightId);
    await back(s.number, 1000, weightId).then((r) => expect(r.status).toBe(201));
    expect(await rowOf(s.number)).toMatchObject({ remainingQty: 1500, fullyReturned: false });
    await back(s.number, 1499, weightId).then((r) => expect(r.status).toBe(201));
    expect(await rowOf(s.number)).toMatchObject({ remainingQty: 0, fullyReturned: true });
  });

  it('the row total is the receipt total the customer paid, tax included', async () => {
    await db.setting.upsert({ where: { key: 'vatRegistered' }, update: { value: '1' }, create: { key: 'vatRegistered', value: '1' } });
    await db.setting.upsert({ where: { key: 'vatPct' }, update: { value: '14' }, create: { key: 'vatPct', value: '14' } });
    const s = await sell(2);
    const receipt = (await get(`/sales/${s.number}`)).body;
    const row = await rowOf(s.number);
    expect(row.totalPiasters).toBe(receipt.totalPiasters);
    expect(row.totalPiasters).toBe(s.totalPiasters);
    // prices are tax-inclusive, so the total the row shows is the total the receipt shows, VAT already in it
    expect(receipt.vatPiasters).toBeGreaterThan(0);
    await db.setting.update({ where: { key: 'vatRegistered' }, data: { value: '0' } });
  });

  it('the item count is the number of lines, even when the same item is on two of them', async () => {
    const s = (await post('/sales', { lines: [{ itemId, qty: 1 }, { itemId, qty: 2 }], cashPiasters: 100000 })).body;
    expect((await rowOf(s.number)).lineCount).toBe(2);
  });

  it('asking for one receipt by its number answers with that receipt alone', async () => {
    const a = await sell(1), b = await sell(1);
    const got = (await get(`/sales/for-return?number=${a.number}`)).body as any[];
    expect(got.map((r) => r.number)).toEqual([a.number]);
    expect(got.map((r) => r.number)).not.toContain(b.number);
  });

  it('a day where every receipt was cancelled is an empty list, not an error', async () => {
    const s = await sell(1);
    await post(`/sales/${s.number}/void`, { reason: 'غلط' }).expect(201);
    const rows = await list();
    expect(rows.map((r) => r.number)).not.toContain(s.number);
    const other = (await get('/sales/for-return?date=2020-01-01')).body;
    expect(other).toEqual([]);
  });

  it('a receipt that changed after the list was read shows its new state on the next read', async () => {
    const s = await sell(1);
    expect(await rowOf(s.number)).toMatchObject({ fullyReturned: false });
    await back(s.number, 1).then((r) => expect(r.status).toBe(201));
    expect(await rowOf(s.number)).toMatchObject({ fullyReturned: true, remainingQty: 0 });
  });
});
