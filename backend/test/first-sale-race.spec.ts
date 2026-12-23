import { Test } from '@nestjs/testing';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

describe('first sales at the same moment on a fresh database', () => {
  it('all succeed, numbers 1..n with no gaps (no counter clash)', async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    const app = m.createNestApplication(); await app.init(); const db = app.get(PrismaService); const h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","PartyEntry","Expense","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    const A = (t: string) => ({ Authorization: `Bearer ${t}` });
    const owner = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    const cs: string[] = [];
    for (let i = 1; i <= 4; i++) await request(h).post('/users').set(A(owner)).send({ username: 'c' + i, password: 'passw0rd1!', fullName: 'c' + i, job: 'CASHIER' }).expect(201);
    await db.user.updateMany({ data: { mustChangePassword: false } });
    for (let i = 1; i <= 4; i++) { const t = (await request(h).post('/auth/login').send({ username: 'c' + i, password: 'passw0rd1!' })).body.token; cs.push(t); await request(h).post('/shift/open').set(A(t)).send({ floatPiasters: 0 }).expect(201); }
    const item = (await request(h).post('/items').set(A(owner)).send({ name: 'شاي', barcode: '1', pricePiasters: 1000, costPiasters: 700 })).body.id;
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId: item, qty: 50 }).expect(201);
    expect(await db.counter.count()).toBe(0);
    const res = await Promise.all(cs.map(t => request(h).post('/sales').set(A(t)).send({ lines: [{ itemId: item, qty: 1 }], cashPiasters: 1000 })));
    expect(res.map(r => r.status)).toEqual([201, 201, 201, 201]);
    expect((await db.sale.findMany({ select: { number: true } })).map(s => s.number).sort()).toEqual([1, 2, 3, 4]);
    await app.close();
  });
});
