import { Test } from '@nestjs/testing';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/** Month-end style check (Rafeeq file 114 ideas, own hand-computed numbers): profit, drawer shortage, stock count, stock value. */
describe('month-end numbers', () => {
  let app: any, db: PrismaService, h: any, tok = '';
  const A = () => ({ Authorization: `Bearer ${tok}` });
  const d0 = new Date(), pad = (n: number) => String(n).padStart(2, '0');
  const today = `${d0.getFullYear()}-${pad(d0.getMonth() + 1)}-${pad(d0.getDate())}`; // the server's day is the local day
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","Shift","Item","Counter","Setting","Expense","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
  });
  afterAll(async () => { await app.close(); });

  it('profit = sales - cost - returns - expenses; drawer shortage; count difference; stock value', async () => {
    const mk = async (name: string, price: number, cost: number, qty: number) => {
      const it = (await request(h).post('/items').set(A()).send({ name, pricePiasters: price, costPiasters: cost }).expect(201)).body;
      await request(h).post('/stock/receive').set(A()).send({ itemId: it.id, qty }).expect(201);
      return it.id as number;
    };
    const a = await mk('أ', 1000, 600, 100), b = await mk('ب', 5000, 3000, 20);
    await request(h).post('/shift/open').set(A()).send({ floatPiasters: 0 }).expect(201);
    const s1 = (await request(h).post('/sales').set(A()).send({ lines: [{ itemId: a, qty: 10 }, { itemId: b, qty: 2 }], discountPiasters: 500, cashPiasters: 19500, clientKey: 'm1' }).expect(201)).body;
    await request(h).post('/sales').set(A()).send({ lines: [{ itemId: a, qty: 5 }], cashPiasters: 5000, clientKey: 'm2' }).expect(201);
    const ret = (await request(h).post(`/sales/${s1.number}/return`).set(A()).send({ lines: [{ saleLineId: s1.lines[0].id, qty: 2 }], reason: 'x', clientKey: 'm-r' }).expect(201)).body;
    expect(ret.refundPiasters).toBe(1950); // 2 x 10.00 less its share (0.50 x 2/20) of the invoice discount
    const cats = (await request(h).get('/expenses/categories').set(A()).expect(200)).body;
    await request(h).post('/expenses').set(A()).send({ categoryId: cats[0].id, amountPiasters: 1000, fromDrawer: false, date: today }).expect(201);
    const t = (await request(h).get(`/reports/by-day?from=${today}&to=${today}`).set(A()).expect(200)).body.totals;
    expect(t.grossPiasters).toBe(24500);
    expect(t.returnsPiasters).toBe(1950);
    expect(t.netPiasters).toBe(22550);
    expect(t.profitPiasters).toBe(8750); // (19500-12000) + (5000-3000) - (1950-1200)
    expect(t.expensesPiasters).toBe(1000);
    expect(t.profitAfterExpensesPiasters).toBe(7750);
    // drawer: 19500 + 5000 - 1950 = 22550 expected; counted 22450 = 1.00 short
    const close = (await request(h).post('/shift/close').set(A()).send({ countedPiasters: 22450 }).expect(201)).body;
    expect(close.expectedPiasters).toBe(22550);
    expect(close.differencePiasters).toBe(-100); expect(close.result).toBe('SHORT');
    // stock: A 100-10-5+2 = 87, B 20-2 = 18; count A as 85
    const cnt = (await request(h).post('/stock/count').set(A()).send({ itemId: a, counted: 85 }).expect(201)).body;
    expect(JSON.stringify(cnt)).toContain('-2');
    const sv = (await request(h).get('/reports/stock-value').set(A()).expect(200)).body;
    expect(JSON.stringify(sv)).toContain('105000'); // 85 x 6.00 + 18 x 30.00
  });
});
