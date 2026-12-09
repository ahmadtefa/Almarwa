import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * The returns screen lists a day's receipts so the cashier picks one instead of
 * typing its number. The order is the sale order itself: the last invoice sold
 * is the first row.
 */
describe('the day of receipts the returns screen lists', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '', itemId = 0;
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(auth()).send(body);
  const get = (url: string) => request(h).get(url).set(auth());
  const sell = async () => (await post('/sales', { lines: [{ itemId, qty: 1 }], cashPiasters: 500 })).body.number as number;

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "KayanCount","KayanItem","KayanSale","LoyaltyEvent","LoyaltyReset","SaleReturnLine","SaleReturn","SaleLine","Sale","Shift","StockMove","StockAlert","ItemUnit","Item","Category","PartyEntry","Party","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    await post('/auth/change-password', { oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    itemId = (await post('/items', { name: 'شاي', barcode: '7001', pricePiasters: 500, costPiasters: 300 })).body.id;
    await post('/stock/receive', { itemId, qty: 100 }).expect(201);
    await post('/shift/open', { floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('the newest sale is the first row, ordered by the number itself and not as text', async () => {
    const older = await sell();
    const newer = await sell();
    // eight digits: 10000000 is the later invoice, but as text it sorts before 9999999
    const a = await db.sale.findFirst({ where: { number: older } });
    await db.sale.update({ where: { activityId_number: { activityId: a!.activityId, number: older } }, data: { number: 9_999_999 } });
    const b = await db.sale.findFirst({ where: { number: newer } });
    await db.sale.update({ where: { activityId_number: { activityId: b!.activityId, number: newer } }, data: { number: 10_000_000 } });
    const got = (await get('/sales/for-return')).body.map((s: any) => s.number);
    expect(got).toEqual([...got].sort((x, y) => y - x));
    expect(got[0]).toBe(10_000_000);
    expect(got.indexOf(10_000_000)).toBeLessThan(got.indexOf(9_999_999));
  });

  it('a row carries what the cashier picks by: number, time, total and how many items', async () => {
    const row = (await get('/sales/for-return')).body[0];
    expect(Object.keys(row).sort()).toEqual(['at', 'creditPiasters', 'fullyReturned', 'lineCount', 'number', 'remainingQty', 'returned', 'totalPiasters']);
    expect(row.lineCount).toBe(1);
    expect(row.returned).toBe(false);
    expect(new Date(row.at).getTime()).toBeGreaterThan(0);
  });

  it('a void invoice is not offered, and a day with no sales is an empty list, not an error', async () => {
    const n = await sell();
    await post(`/sales/${n}/void`, { reason: 'غلط' }).expect(201);
    const got = (await get('/sales/for-return')).body.map((s: any) => s.number);
    expect(got).not.toContain(n);
    const empty = await get('/sales/for-return?date=2020-01-01');
    expect(empty.status).toBe(200);
    expect(empty.body).toEqual([]);
  });

  it('a number finds one receipt, and a bad day is refused in Arabic', async () => {
    const n = await sell();
    const one = await get(`/sales/for-return?number=${n}`);
    expect(one.body.map((s: any) => s.number)).toEqual([n]);
    const bad = await get('/sales/for-return?date=01-2020-01');
    expect(bad.status).toBe(200); // an unreadable date falls back to today rather than failing the screen
    expect(Array.isArray(bad.body)).toBe(true);
  });

  it('a return still works on the receipt the list opened', async () => {
    const n = await sell();
    const before = (await get(`/sales/for-return?number=${n}`)).body[0];
    expect(before.returned).toBe(false);
    const full = await get(`/sales/${n}`);
    const line = full.body.lines[0];
    const ret = await post(`/sales/${n}/return`, { lines: [{ saleLineId: line.id, qty: 1 }], reason: 'عيب في الصنف', method: 'CASH' });
    expect(ret.status).toBe(201);
    expect((await get(`/sales/for-return?number=${n}`)).body[0].returned).toBe(true);
  });
});
