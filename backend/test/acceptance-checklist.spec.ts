import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * بنود القبول السبعة في ملاحظات المراجعة (v1.2) اللي بتتحقق على السيرفر:
 * ١) الباركود بيجيب الصنف المطابق بالكود الكامل، والكود اللي مش موجود بيترفض.
 * ٥) فاتورة من الطابور لو اتبعتت مرتين بمفتاحها ما تتسجلش مرتين.
 * ٦) شاشة العرض: بتتقرا بالمفتاح بس، ومن غير مفتاح بترجع فاضية.
 * ٧) كارت الكاشير مش باركود صنف، فمش بيتحوّل لسطر في الفاتورة.
 * البنود اللي بتتحقق على الشاشة في app/test/acceptance_checks_test.dart.
 */
describe('بنود القبول: الباركود، التكرار، شاشة العرض، كارت الكاشير', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(auth()).send(body);
  const get = (url: string) => request(h).get(url).set(auth());
  const items: Record<string, any> = {};

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "AuditLog","Installment","InstallmentPlan","PartyEntry","SaleReturnLine","SaleReturn","SaleLine","Sale","StockMove","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    await post('/shift/open', { floatPiasters: 100000 }).expect(201);
    // الأصناف اللي في الملف: باركودات قريبة من بعض
    for (const [barcode, name, price] of [['6221001', 'شاي', 2500], ['6221002', 'شاي أخضر', 2500], ['62210010', 'شاي بالنعناع', 3000]] as const) {
      items[barcode] = (await post('/items', { name, barcode, pricePiasters: price, costPiasters: 1000 })).body;
      await post('/stock/receive', { itemId: items[barcode].id, qty: 100 }).expect(201);
    }
  });
  afterAll(async () => { await app.close(); });

  it('١) كل باركود بيرجّع صنفه بالكود والاسم والسعر، تلات مرات ورا بعض وبالترتيب المعكوس', async () => {
    const order = ['6221001', '6221002', '62210010'];
    for (const pass of [order, [...order].reverse(), ['6221002', '6221002']]) {
      for (const code of pass) {
        const r = await get(`/items/barcode/${code}`).expect(200);
        expect(r.body.id).toBe(items[code].id);
        expect(r.body.name).toBe(items[code].name);
        expect(r.body.pricePiasters).toBe(items[code].pricePiasters);
      }
    }
    // الباركود الطويل ما بيرجّعش الصنف اللي باركوده بادئة منه
    const long = await get('/items/barcode/62210010').expect(200);
    expect(long.body.id).toBe(items['62210010'].id);
    expect(long.body.name).toBe('شاي بالنعناع');
  });

  it('١ب) باركود مش مسجل بيترفض برسالة واضحة، وما بيرجّعش أي صنف', async () => {
    const r = await get('/items/barcode/9999999');
    expect(r.status).toBe(404);
    expect(`${r.body.message ?? ''}`).toContain('مش مسجل');
    expect(r.body.id).toBeUndefined();
  });

  it('٧) كارت الكاشير: بيتعرف كارت، ومش باركود صنف', async () => {
    const created = await post('/users', { username: 'cashier1', fullName: 'كاشير اختبار', password: 'cashier1234', role: 'CASHIER' });
    const list = (await get('/users').expect(200)).body as any[];
    const cashierId = (created.body?.id ?? (created.body?.user?.id) ?? list.find(u => u.username === 'cashier1')?.id);
    expect(cashierId).toBeTruthy();
    const badge = await request(h).put(`/users/${cashierId}/badge`).set(auth()).send({ code: 'CARD-ACCEPT-1' });
    expect([200, 201]).toContain(badge.status);
    const check = await get('/auth/badge-check?code=CARD-ACCEPT-1').expect(200);
    expect(check.body.isBadge).toBe(true);
    expect(check.body.name).toBe('كاشير اختبار');
    // ونفس الكود مش صنف: القراءة كباركود بترفض، فما ينفعش يتحوّل لسطر في الفاتورة
    const asItem = await get('/items/barcode/CARD-ACCEPT-1');
    expect(asItem.status).toBe(404);
    // وكارت مش مسجل ما بيتعرفش ككارت
    const unknown = await get('/auth/badge-check?code=CARD-NOBODY').expect(200);
    expect(unknown.body.isBadge).toBe(false);
  });

  it('٥) فاتورة الطابور لو اتبعتت مرتين بنفس المفتاح بتتسجل مرة واحدة', async () => {
    const party = (await post('/parties', { name: 'عميل الأوفلاين', kind: 'CUSTOMER', phone: '01000000123' })).body.id;
    const key = 'offline-acceptance-key-1';
    const payload = { partyId: party, clientKey: key, cashPiasters: 12000, cardPiasters: 0,
      lines: [{ itemId: items['6221001'].id, qty: 1 }] };
    const first = await post('/sales', payload).expect(201);
    const second = await post('/sales', payload);
    // نفس المفتاح: مفيش مستند تاني (نفس الرقم أو رفض واضح)، والمستندات على السيرفر واحد
    const count = await db.sale.count({ where: { clientKey: key } });
    expect(count).toBe(1);
    if (second.status === 201) expect(second.body.number).toBe(first.body.number);
    else expect([409, 400]).toContain(second.status);
  });

  it('٦) شاشة العرض: المفتاح هو اللي بيحمي القراءة، ومن غيره الشاشة فاضية', async () => {
    const pushed = await post('/display/live', { shopName: 'المحل', lines: 1, totalPiasters: 2500,
      items: [{ name: 'شاي', qty: '1', totalPiasters: 2500 }] }).expect(201);
    const key = pushed.body.key;
    expect(`${key}`.length).toBeGreaterThanOrEqual(8);
    const shown = await request(h).get(`/display/live?k=${key}`).expect(200); // الشاشة نفسها عامة بالمفتاح
    expect(shown.body.totalPiasters).toBe(2500);
    expect(shown.body.items.length).toBe(1);
    const noKey = await request(h).get('/display/live').expect(200);
    expect(noKey.body.items).toEqual([]);
    const wrongKey = await request(h).get('/display/live?k=deadbeef').expect(200);
    expect(wrongKey.body.items).toEqual([]);
  });
});
