import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/** Owner UAT day (Rafeeq file): 10 sales + 1 return, numbers hand-computed in the file. */
describe('UAT supermarket day', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '';
  const A = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
  });
  afterAll(async () => { await app.close(); });

  it('matches 1066 / 22 / 1044 / 711 / 333 / 38 / 1173 and stock table', async () => {
    const mk = async (name: string, price: number, qty: number, weight = false) => {
      const it = (await request(h).post('/items').set(A()).send({ name, pricePiasters: price, costPiasters: 0, unitType: weight ? 'WEIGHT' : 'PIECE' }).expect(201)).body;
      await request(h).post('/stock/receive').set(A()).send({ itemId: it.id, qty }).expect(201);
      return it.id as number;
    };
    const rice = await mk('أرز', 3800, 40), oil = await mk('زيت', 9250, 24), tea = await mk('شاي', 4500, 30), sugar = await mk('سكر', 3000, 30),
      milk = await mk('لبن', 4000, 30), tom = await mk('طماطم', 1250, 20000, true), banana = await mk('موز', 2400, 15000, true);
    await request(h).post('/shift/open').set(A()).send({ floatPiasters: 50000 }).expect(201);
    let k = 0;
    const sale = async (lines: any[], o: any) => (await request(h).post('/sales').set(A()).send({ lines, clientKey: `u${k++}`, ...o }).expect(201)).body;
    const s1 = await sale([{ itemId: rice, qty: 2 }], { cashPiasters: 7600 });
    await sale([{ itemId: oil, qty: 1 }], { cashPiasters: 9250 });
    await sale([{ itemId: oil, qty: 1 }], { cashPiasters: 0, cardPiasters: 9250 });
    await sale([{ itemId: rice, qty: 1 }, { itemId: oil, qty: 1 }], { discountPiasters: 1000, cashPiasters: 12050 });
    await sale([{ itemId: banana, qty: 1250 }, { itemId: tom, qty: 800 }], { cashPiasters: 4000 });
    await sale([{ itemId: tea, qty: 2 }, { itemId: sugar, qty: 1 }], { discountPiasters: 1200, cashPiasters: 0, cardPiasters: 10800 });
    await sale([{ itemId: milk, qty: 2 }, { itemId: sugar, qty: 2 }], { cashPiasters: 14000 });
    await sale([{ itemId: rice, qty: 3 }, { itemId: tea, qty: 1 }], { cashPiasters: 15900 });
    await sale([{ itemId: milk, qty: 1 }, { itemId: oil, qty: 1 }], { cashPiasters: 0, cardPiasters: 13250 });
    await sale([{ itemId: tea, qty: 1 }, { itemId: rice, qty: 1 }], { cashPiasters: 8300 });
    const line = s1.lines[0];
    await request(h).post(`/sales/${s1.number}/return`).set(A()).send({ lines: [{ saleLineId: line.id, qty: 1 }], reason: 'اختبار', clientKey: 'r1' }).expect(201);
    // returning more than what is left is refused
    expect((await request(h).post(`/sales/${s1.number}/return`).set(A()).send({ lines: [{ saleLineId: line.id, qty: 2 }], reason: 'اختبار', clientKey: 'r2' })).status).toBe(400);
    const stock = async (id: number) => (await db.item.findUnique({ where: { id } }))!.stock;
    expect([await stock(rice), await stock(oil), await stock(tea), await stock(sugar), await stock(milk), await stock(tom), await stock(banana)]).toEqual([34, 20, 26, 27, 27, 19200, 13750]);
    const today = new Date().toLocaleDateString('en-CA');
    const day = (await request(h).get(`/reports/by-day?from=${today}&to=${today}`).set(A()).expect(200)).body;
    console.log('UAT by-day ' + JSON.stringify(day.totals ?? day));
    const sales = await db.sale.findMany();
    expect(sales.length).toBe(10);
    const sum = (f: (x: any) => number) => sales.reduce((a, x) => a + f(x), 0);
    expect(sum(x => x.subtotalPiasters)).toBe(106600);
    expect(sum(x => x.discountPiasters)).toBe(2200);
    expect(sum(x => x.totalPiasters)).toBe(104400);
    expect(sum(x => x.cashPiasters - x.changePiasters)).toBe(71100);
    expect(sum(x => x.cardPiasters)).toBe(33300);
    const ret = await db.saleReturn.findMany();
    expect(ret.length).toBe(1); expect(ret.reduce((a, r) => a + r.refundCashPiasters, 0)).toBe(3800);
    const close = await request(h).post('/shift/close').set(A()).send({ countedPiasters: 117300 }).expect(201);
    expect(close.body.expectedPiasters).toBe(117300); expect(close.body.differencePiasters).toBe(0);
  });
});
