import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { KayanService } from '../src/kayan/kayan.service';

/**
 * An office that holds two active companies refuses a sign-in that does not name
 * the company. The till has to ask for the code once, in Arabic, keep it, and
 * carry on with the sales and the transfers that waited.
 */
describe('a KAYAN office with more than one company', () => {
  let app: INestApplication, db: PrismaService, h: any, kayan: KayanService, tok = '', itemId = 0;
  const COMPANY = 'company-uuid-1';
  const auth = (t = tok) => ({ Authorization: `Bearer ${t}` });
  const post = (url: string, body: any = {}, t = tok) => request(h).post(url).set(auth(t)).send(body);
  const get = (url: string, t = tok) => request(h).get(url).set(auth(t));

  let companies = 2;
  const sales: any[] = [];
  const transfers: any[] = [];
  const reply = (status: number, json: any) => ({ status, text: async () => JSON.stringify(json) }) as any;
  const fakeKayan = async (url: any, init: any) => {
    const path = String(url).replace(/^.*\/api\/v1/, '');
    const body = init?.body ? JSON.parse(init.body) : null;
    if (path === '/pos/pair') return reply(201, { username: 'pos-pos-01', password: 'device-secret', deviceCode: 'POS-01' });
    if (path === '/auth/login') {
      // the office's own rule: several active companies, so the code has to be named
      if (companies > 1 && !body?.companyCode) {
        return reply(400, { code: 'LOGIN_COMPANY_CODE_REQUIRED', message: 'This installation holds more than one company. Type the company code with the username' });
      }
      if (companies > 1 && String(body.companyCode).toUpperCase() !== 'SHOP') return reply(401, { message: 'Invalid username or password' });
      return reply(201, { accessToken: 'kayan-access' });
    }
    // every other route needs the session the sign-in gives: no token, no answer
    if (!init?.headers?.authorization) return reply(401, { message: 'Unauthorized' });
    if (path === '/pos/bootstrap') return reply(200, {
      company: { id: COMPANY, nameAr: 'شركة' },
      stock: [{ itemId: 'k-tea', quantity: '40.0000' }],
      items: [{ id: 'k-tea', code: 'T1', barcode: '7001', nameAr: 'شاي كيان', salePrice: '12.5000', isActive: true }],
      cashiers: [],
    });
    if (path === '/pos/sales') {
      sales.push(...body.sales);
      return reply(201, { sales: body.sales.map((s: any) => ({ clientKey: s.clientKey, status: 'SYNCED', invoiceId: 'inv-1', invoiceNumber: 'SI-1', reason: null, message: null })) });
    }
    if (path === '/pos/transfers') { transfers.push(body); return reply(201, { id: 'tr-1', number: 'TR-1' }); }
    return reply(404, { message: 'no such route' });
  };

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService); h = app.getHttpServer(); kayan = app.get(KayanService);
    kayan.fetcher = fakeKayan as any;
    await db.$executeRawUnsafe('TRUNCATE "KayanCount","KayanItem","KayanSale","LoyaltyEvent","LoyaltyReset","SaleReturnLine","SaleReturn","SaleLine","Sale","Shift","StockMove","StockAlert","ItemUnit","Item","Category","PartyEntry","Party","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    await post('/auth/change-password', { oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    itemId = (await post('/items', { name: 'صنف', barcode: '5555', pricePiasters: 500, costPiasters: 300 })).body.id;
    await post('/stock/receive', { itemId, qty: 10 }).expect(201);
    await post('/shift/open', { floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('pairing without the code connects nothing, says why in Arabic, and the till keeps selling', async () => {
    const r = await post('/kayan/pair', { server: '192.168.1.20:3000', deviceCode: 'POS-01', pairingCode: 'GOOD-CODE' });
    expect(r.status).toBe(201);
    expect(r.body).toMatchObject({ configured: true, connected: false, needsCompanyCode: true });
    // the manager reads Arabic with the fix, never the office's English sentence
    expect(String(r.body.lastError)).toContain('أكتر من شركة');
    expect(String(r.body.lastError)).toContain('إعدادات الشركات');
    expect(String(r.body.lastError)).not.toMatch(/company|username/i);
    // a sale still posts at the till; it waits instead of failing
    expect((await post('/sales', { lines: [{ itemId, qty: 1 }], cashPiasters: 500 })).status).toBe(201);
    // a transfer says the same Arabic reason, and reaches nothing
    const tr = await post('/kayan/transfers', { fromWarehouseId: 'w1', toWarehouseId: 'w2', lines: [{ kayanId: 'k-tea', quantity: '1' }] });
    expect(tr.status).toBe(409);
    expect(String(tr.body.message)).toContain('المشكلة');
    expect(String(tr.body.message)).toContain('أكتر من شركة');
    expect(String(tr.body.message)).not.toMatch(/company/i);
    expect(sales.length).toBe(0);
    expect(transfers.length).toBe(0);
  });

  it('saving the code connects at once, and a sale and a transfer go through to the office', async () => {
    const r = await post('/kayan/company-code', { code: 'shop' });
    expect(r.status).toBe(201);
    expect(r.body).toMatchObject({ connected: true, needsCompanyCode: false, companyCode: 'SHOP' });
    // the catalogue arrived on the same sign-in, so the till sells the office's own item
    const tea = await db.item.findFirst({ where: { barcode: '7001' } });
    expect(tea).toMatchObject({ name: 'شاي كيان', pricePiasters: 1250 });
    expect((await post('/sales', { lines: [{ itemId: tea!.id, qty: 2 }], cashPiasters: 2500 })).status).toBe(201);
    await kayan.sync();
    expect(sales).toHaveLength(1);
    expect(sales[0].lines).toEqual([{ itemId: 'k-tea', quantity: '2', unitPrice: '12.5000' }]);
    const tr = await post('/kayan/transfers', { fromWarehouseId: 'w1', toWarehouseId: 'w2', lines: [{ kayanId: 'k-tea', quantity: '2' }] });
    expect(tr.status).toBe(201);
    expect(transfers.length).toBe(1);
  });

  it('the code typed on the pairing screen is kept with the connection and used at once', async () => {
    await request(h).delete('/kayan/pair').set(auth(tok));
    const r = await post('/kayan/pair', { server: '192.168.1.20:3000', deviceCode: 'POS-01', pairingCode: 'GOOD-CODE', companyCode: 'shop' });
    expect(r.status).toBe(201);
    expect(r.body).toMatchObject({ configured: true, connected: true, needsCompanyCode: false, companyCode: 'SHOP' });
  });

  it('a wrong code is refused in Arabic and changes nothing', async () => {
    const bad = await post('/kayan/company-code', { code: '!!!' });
    expect(bad.status).toBe(400);
    expect(String(bad.body.message)).toContain('كود الشركة غلط');
    // the saved code is untouched by a refused one
    expect((await get('/kayan/status')).body.companyCode).toBe('SHOP');
  });
});
