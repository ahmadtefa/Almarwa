import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { KayanService } from '../src/kayan/kayan.service';

/**
 * One sale reaches the office once.
 *
 * Two sends can be asked for at the same moment: a sale nudges one, and a manager (or a screen) asks for another.
 * If the second gets past the "one at a time" check before the first has claimed it, both take the same PENDING
 * row and the office is told about one sale twice. The check has to be claimed before the first await.
 */
describe('one sale is sent once', () => {
  let app: INestApplication, db: PrismaService, h: any, kayan: KayanService, tok = '', itemId = 0, tea: any;
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(auth()).send(body);
  const get = (url: string) => request(h).get(url).set(auth());

  /// Every clientKey the office was told about, in the order the calls arrived.
  const sent: string[] = [];
  const reply = (status: number, json: any) => ({ status, text: async () => JSON.stringify(json) }) as any;
  const fakeKayan = async (url: any, init: any) => {
    const path = String(url).replace(/^.*\/api\/v1/, '');
    const body = init?.body ? JSON.parse(init.body) : null;
    if (path === '/pos/pair') return reply(201, { username: 'pos-pos-01', password: 'device-secret', deviceCode: 'POS-01' });
    if (path === '/auth/login') return reply(201, { accessToken: 'kayan-access' });
    if (!init?.headers?.authorization) return reply(401, { message: 'Unauthorized' });
    if (path === '/pos/bootstrap') return reply(200, {
      company: { id: 'company-uuid-1', nameAr: 'شركة' },
      stock: [{ itemId: 'k-tea', quantity: '40.0000' }],
      items: [{ id: 'k-tea', code: 'T1', barcode: '7001', nameAr: 'شاي كيان', salePrice: '12.5000', isActive: true }],
      cashiers: [],
    });
    if (path === '/pos/sales') {
      // a slow answer on purpose: both callers are inside the send while the office is still thinking
      await new Promise((r) => setTimeout(r, 40));
      for (const s of body.sales) sent.push(String(s.clientKey));
      return reply(201, { sales: body.sales.map((s: any) => ({ clientKey: s.clientKey, status: 'SYNCED', invoiceId: 'inv-1', invoiceNumber: 'SI-1', reason: null, message: null })) });
    }
    if (path === '/pos/transfers') return reply(201, { id: 'tr-1', number: 'TR-1' });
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
    await post('/stock/receive', { itemId, qty: 20 }).expect(201);
    await post('/shift/open', { floatPiasters: 0 }).expect(201);
    await post('/kayan/pair', { server: '192.168.1.20:3000', deviceCode: 'POS-01', pairingCode: 'GOOD-CODE' }).expect(201);
    // المكتب عرّف صنفه في القراءة الأولى، والبيع لازم يبقى على صنف المكتب عشان يترحّل
    tea = await db.item.findFirst({ where: { barcode: '7001' } });
    expect(tea).not.toBeNull();
  });
  afterAll(async () => { await app.close(); });

  it('a sale, a nudge and two sends asked for in the same moment: the office hears about it once', async () => {
    // بيعة جديدة بتنادي إرسال من نفسها، وفي نفس اللحظة الشاشة بتطلب إرسال تاني ومسؤول بيدوس «أرسل الآن»
    const sale = await post('/sales', { lines: [{ itemId: tea.id, qty: 1 }], cashPiasters: 1250 });
    expect(sale.status).toBe(201);
    await Promise.all([kayan.sync(), kayan.sync()]);
    await new Promise((r) => setTimeout(r, 400)); // ونسيب أي إرسال اتأخر يخلص
    const number = sale.body.number;
    const mine = sent.filter((k) => k.endsWith(`-L1-${number}`));
    expect(mine).toHaveLength(1);
    expect(sent).toHaveLength(new Set(sent).size); // مفيش أي بيعة اتبعتت مرتين
  });

  it('two sends over one queued row, with no nudge involved: still one POST', async () => {
    const sale = await post('/sales', { lines: [{ itemId: tea.id, qty: 2 }], cashPiasters: 2500 });
    expect(sale.status).toBe(201);
    // نستنى الإرسال اللي البيعة عملته، وبعدها بنحط الصف في الطابور تاني بإيدينا ونطلب إرسالين مع بعض
    await new Promise((r) => setTimeout(r, 400));
    const before = sent.length;
    const row = await db.kayanSale.findFirst({ where: { saleId: sale.body.id } });
    expect(row).not.toBeNull();
    await db.kayanSale.update({ where: { saleId: row!.saleId }, data: { status: 'PENDING', tries: 0, lastTryAt: null } });
    await Promise.all([kayan.sync(), kayan.sync()]);
    await new Promise((r) => setTimeout(r, 300));
    expect(sent.length - before).toBe(1); // صف واحد، إرسال واحد
  });
});
