import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * تاريخ أي معاملة = النهارده من غير ما المستخدم يكتبه: الفاتورة والمرتجع والشراء والمصروف والجرد
 * وسند القبض/الدفع كلهم بيتسجلوا بتاريخ اللحظة اللي اتعملوا فيها.
 */
describe('every document is dated today by itself', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '';
  const au = () => ({ Authorization: `Bearer ${tok}`, 'x-activity': '1' });
  const isToday = (d: any) => {
    const x = new Date(d), n = new Date();
    return x.getFullYear() === n.getFullYear() && x.getMonth() === n.getMonth() && x.getDate() === n.getDate();
  };

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "AuditLog","PurchaseLine","Purchase","SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","Shift","Item","Party","PartyEntry","Expense","ExpenseCategory","StocktakeLine","Stocktake","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    tok = l.body.token;
    if (l.body.mustChangePassword) {
      await request(h).post('/auth/change-password').set(au()).send({ oldPassword: 'admin1234', newPassword: 'Almarwa-2026-x' }).expect(201);
      tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'Almarwa-2026-x' })).body.token;
    }
    await request(h).post('/shift/open').set(au()).send({ floatPiasters: 100000 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('a sale, a purchase, an expense, a return and a stocktake all carry today', async () => {
    const item = (await request(h).post('/items').set(au()).send({ name: 'زيت', barcode: '8801', pricePiasters: 6000, costPiasters: 4000 }).expect(201)).body.id;
    await request(h).post('/stock/receive').set(au()).send({ itemId: item, qty: 50 }).expect(201);
    const sup = (await request(h).post('/parties').set(au()).send({ name: 'مورد', kind: 'SUPPLIER' }).expect(201)).body.id;

    const sale = (await request(h).post('/sales').set(au()).send({ lines: [{ itemId: item, qty: 2 }] }).expect(201)).body;
    expect(isToday(sale.at)).toBe(true);

    const purchase = (await request(h).post('/purchases').set(au()).send({ supplierId: sup, lines: [{ itemId: item, qty: 10, costPiasters: 4000 }] }).expect(201)).body;
    expect(isToday(purchase.at)).toBe(true);

    const cat = (await request(h).post('/expenses/categories').set(au()).send({ name: 'نقل' }).expect(201)).body.id;
    const exp = (await request(h).post('/expenses').set(au()).send({ categoryId: cat, amountPiasters: 2500, note: 'تاكسي' }).expect(201)).body;
    expect(isToday(exp.at)).toBe(true);

    const ret = (await request(h).post(`/sales/${sale.number}/return`).set(au()).send({ reason: 'تجربة' }).expect(201)).body;
    const retRow = await db.saleReturn.findUnique({ where: { id: ret.id } });
    expect(isToday(retRow!.at)).toBe(true);

    const st = (await request(h).post('/stocktakes').set(au()).send({ note: 'جرد' }).expect(201)).body;
    const stRow = await db.stocktake.findFirst({ where: { number: st.number } });
    expect(isToday(stRow!.createdAt)).toBe(true);
  });
});
