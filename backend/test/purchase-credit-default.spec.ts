import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * A shop types the goods first and pays later. A purchase invoice with the paid amount left empty is a full
 * credit on the supplier's account (آجل), not a paid invoice: only a number the user wrote makes it cash.
 * The rule is applied when the invoice is saved, so an old invoice keeps the numbers it was saved with.
 */
describe('a purchase with no paid amount is a full credit', () => {
  let app: INestApplication, db: PrismaService, h: any, owner = '', sup = 0, itemId = 0;
  const A = (t: string) => ({ Authorization: `Bearer ${t}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(A(owner)).send(body);
  const stmt = async () => (await request(h).get(`/parties/${sup}`).set(A(owner)).expect(200)).body;

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleLine","Sale","PartyEntry","AuditLog","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    owner = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    sup = (await post('/parties', { name: 'شركة الزيوت', kind: 'SUPPLIER' })).body.id;
    itemId = (await post('/items', { name: 'زيت', barcode: '222', pricePiasters: 1500, costPiasters: 1000 })).body.id;
    await post('/stock/receive', { itemId, qty: 100 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('an empty paid amount saves the invoice on the supplier account: paid 0, the whole total owed', async () => {
    const p = (await post('/purchases', { supplierId: sup, lines: [{ itemId, qty: 10, costPiasters: 1000 }] }).expect(201)).body;
    expect(p.paidPiasters).toBe(0);
    expect(p.totalPiasters).toBe(10000);
    expect(p.creditPiasters).toBe(10000);
    expect(p.paySource).toBe('CREDIT');
    const st = await stmt();
    expect(st.boughtPiasters).toBe(10000);
    expect(st.paidPiasters).toBe(0);
    expect(st.remainingPiasters).toBe(10000);
  });

  it('a number the user wrote makes it cash, and the rest stays on the account', async () => {
    const p = (await post('/purchases', { supplierId: sup, paidPiasters: 4000, lines: [{ itemId, qty: 5, costPiasters: 1000 }] }).expect(201)).body;
    expect(p.paidPiasters).toBe(4000);
    expect(p.creditPiasters).toBe(1000);
    expect(p.paySource).toBe('OUTSIDE');
    const st = await stmt();
    expect(st.boughtPiasters).toBe(15000); // the whole invoice, not only the unpaid part
    expect(st.paidPiasters).toBe(4000);
    expect(st.remainingPiasters).toBe(11000);
  });

  it('a source the user chose is respected even with an empty paid amount', async () => {
    const p = (await post('/purchases', { supplierId: sup, paySource: 'OUTSIDE', lines: [{ itemId, qty: 1, costPiasters: 1000 }] }).expect(201)).body;
    expect(p.paidPiasters).toBe(1000); // من برّه الدرج with nothing typed = paid in full
    expect(p.creditPiasters).toBe(0);
  });
});
