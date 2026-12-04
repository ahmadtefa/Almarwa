import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * The customers and suppliers lists are ordered by what was really bought. "Really bought" is the invoices minus what
 * came back: an invoice that came back in part still counts for the part that stayed, and a fully returned one counts
 * zero without dropping the customer off the list. Suppliers count their purchase invoices, not only the unpaid part.
 */
describe('customers and suppliers: bought = invoices minus returns', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(auth()).send(body);
  const get = (url: string) => request(h).get(url).set(auth());
  let itemId = 0;

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","LoyaltyReset","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` })
      .send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    itemId = (await post('/items', { name: 'شاي', barcode: '111', pricePiasters: 1000, costPiasters: 700 })).body.id;
    await post('/stock/receive', { itemId, qty: 1000 }).expect(201);
    await post('/shift/open', { floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('a partial return keeps the part he kept, and the list is ordered by that number', async () => {
    const c = (await post('/parties', { name: 'أحمد مصطفى', phone: '01123456789', kind: 'CUSTOMER' })).body;
    const sale = (await post('/sales', { partyId: c.id, lines: [{ itemId, qty: 5 }], cashPiasters: 5000 })).body; // 5,000
    const dbSale = (await db.sale.findFirst({ where: { number: sale.number } }))!;
    const line = (await db.saleLine.findFirst({ where: { saleId: dbSale.id } }))!;
    await post(`/sales/${sale.number}/return`, { lines: [{ saleLineId: line.id, qty: 2 }] }).expect(201); // 2,000 back

    const rows = (await get('/parties?kind=CUSTOMER&sort=value')).body;
    expect(rows[0]).toMatchObject({ id: c.id, purchasesPiasters: 3000 });
    const st = (await get(`/parties/${c.id}`)).body;
    expect(st.boughtPiasters).toBe(3000); // the statement says the same thing
  });

  it('a fully returned invoice counts zero and the customer stays on the list', async () => {
    const c = (await post('/parties', { name: 'سوبر ماركت النور', phone: '01234567890', kind: 'CUSTOMER' })).body;
    const sale = (await post('/sales', { partyId: c.id, lines: [{ itemId, qty: 2 }], cashPiasters: 2000 })).body;
    await post(`/sales/${sale.number}/return`, {}).expect(201); // the whole invoice

    const rows = (await get('/parties?kind=CUSTOMER&sort=value')).body;
    const row = rows.find((r: any) => r.id === c.id);
    expect(row).toBeTruthy();
    expect(row.purchasesPiasters).toBe(0);
  });

  it('a supplier counts his invoices, and paid includes what went at the door', async () => {
    const sup = (await post('/parties', { name: 'شركة النيل للتوزيع', kind: 'SUPPLIER' })).body;
    const r = await post('/purchases', { supplierId: sup.id, paidPiasters: 6000, lines: [{ itemId, qty: 10, costPiasters: 1000 }] });
    expect(r.status).toBe(201); // 10,000, of which 6,000 paid at the door

    let rows = (await get('/parties?kind=SUPPLIER&sort=value')).body;
    expect(rows[0]).toMatchObject({ id: sup.id, purchasesPiasters: 10000 });
    let st = (await get(`/parties/${sup.id}`)).body;
    expect(st.boughtPiasters).toBe(10000); // not 4,000 (only the credit part, as before)
    expect(st.paidPiasters).toBe(6000);
    expect(st.remainingPiasters).toBe(4000);

    const inv = (await get(`/purchases/${r.body.number}`)).body;
    await post(`/purchases/${r.body.number}/return`, { reason: 'تالف', lines: [{ purchaseLineId: inv.lines[0].id, qty: 1 }] }).expect(201);

    rows = (await get('/parties?kind=SUPPLIER&sort=value')).body;
    expect(rows[0].purchasesPiasters).toBe(9000);
  });

  it('the loyalty count follows returns too', async () => {
    const c = (await post('/parties', { name: 'أميرة السيد', phone: '01555667788', kind: 'CUSTOMER' })).body;
    expect(c.id).toBeGreaterThan(0);
    const sale = (await post('/sales', { lines: [{ itemId, qty: 3 }], cashPiasters: 3000, loyaltyPhone: '01555667788' })).body; // 3,000
    const dbSale = (await db.sale.findFirst({ where: { number: sale.number } }))!;
    const line = (await db.saleLine.findFirst({ where: { saleId: dbSale.id } }))!;
    await post(`/sales/${sale.number}/return`, { lines: [{ saleLineId: line.id, qty: 1 }] }).expect(201); // 1,000 back

    const l = (await get('/loyalty/phone/01555667788')).body;
    expect(l.totalPiasters).toBe(2000);
  });
});
