import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import * as fs from 'fs';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * Builds the two statements the screenshots are taken from, through the real API, and writes exactly what the
 * server answers. A screenshot or a printed sheet is never allowed to show numbers a mock made up: the screen,
 * the paper and the server all read the same body.
 */
describe('statement fixtures for the screenshots', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(auth()).send(body);
  const at = (d: number, hh: number, mm: number) => new Date(2026, 11, d, hh, mm, 0);
  const dir = process.env.FIXTURE_DIR ?? '/tmp/shots';
  let item = 0;

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","LoyaltyReset","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    item = (await post('/items', { name: 'سكر كيلو', barcode: '333', pricePiasters: 10251, costPiasters: 8000 })).body.id;
    await post('/stock/receive', { itemId: item, qty: 5000 }).expect(201);
    await post('/shift/open', { floatPiasters: 100000 }).expect(201);
    await db.setting.upsert({ where: { key: 'shopName' }, create: { key: 'shopName', value: 'سوبر ماركت المروه' }, update: { value: 'سوبر ماركت المروه' } }).catch(() => {});
  });
  afterAll(async () => { await app.close(); });

  async function sale(partyId: number, qty: number, price: number, cash: number, d: number, hh: number, mm: number) {
    const s = (await post('/sales', { partyId, lines: [{ itemId: item, qty, pricePiasters: price }], cashPiasters: cash })).body;
    const row = (await db.sale.findFirst({ where: { number: s.number } }))!;
    await db.sale.update({ where: { id: row.id }, data: { at: at(d, hh, mm) } });
    return row;
  }

  it('a customer statement: opening, credit sales, payments, a return, and a payment that was reversed', async () => {
    const id = (await post('/parties', { name: 'أحمد عبد الرحمن', phone: '01001234567', kind: 'CUSTOMER' })).body.id;
    const opening = (await post(`/parties/${id}/entry`, { kind: 'OPENING', amountPiasters: 150000, note: 'رصيد من البرنامج القديم' })).body;
    await db.partyEntry.update({ where: { id: opening.id }, data: { at: at(1, 10, 10) } });

    const s1 = await sale(id, 5, 10251, 15000, 2, 13, 35); // 512.55, of which 362.55 on the account
    const s2 = await sale(id, 5, 9000, 15000, 7, 20, 40); // 450.00, of which 300.00 on the account

    const pay1 = (await post(`/parties/${id}/entry`, { kind: 'PAYMENT', amountPiasters: 100000 })).body;
    await db.partyEntry.update({ where: { id: pay1.id }, data: { at: at(5, 11, 0) } });

    const line2 = (await db.saleLine.findFirst({ where: { saleId: s2.id } }))!;
    const ret = (await post(`/sales/${s2.number}/return`, { lines: [{ saleLineId: line2.id, qty: 2 }] })).body;
    const dbRet = (await db.saleReturn.findFirst({ where: { number: ret.returnNumber } }))!;
    await db.saleReturn.update({ where: { id: dbRet.id }, data: { at: at(8, 14, 15) } });

    const wrong = (await post(`/parties/${id}/entry`, { kind: 'PAYMENT', amountPiasters: 50000 })).body;
    await db.partyEntry.update({ where: { id: wrong.id }, data: { at: at(9, 11, 0) } });
    const rev = (await post(`/parties/${id}/entry/${wrong.id}/reverse`, { reason: 'اتسجلت على الحساب الغلط' })).body;
    await db.partyEntry.update({ where: { id: rev.id }, data: { at: at(9, 11, 20) } });

    await sale(id, 3, 13800, 0, 11, 19, 5); // 414.00 all on the account
    const pay2 = (await post(`/parties/${id}/entry`, { kind: 'PAYMENT', amountPiasters: 46400 })).body;
    await db.partyEntry.update({ where: { id: pay2.id }, data: { at: at(14, 13, 30) } });
    await sale(id, 2, 15950, 0, 16, 20, 10); // 319.00 all on the account

    const body = (await request(h).get(`/parties/${id}`).set(auth()).expect(200)).body;
    const last = body.ledger[body.ledger.length - 1];
    // the invariant the shop asked for: the last figure of the statement IS «المتبقي»
    expect(last.balancePiasters).toBe(body.remainingPiasters);
    expect(body.closingBalancePiasters).toBe(body.remainingPiasters);
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(`${dir}/customer.json`, JSON.stringify(body, null, 1));
    // eslint-disable-next-line no-console
    console.log('CUSTOMER', JSON.stringify({ rows: body.ledger.length, remaining: body.remainingPiasters, bought: body.boughtPiasters, paid: body.paidPiasters }));
  });

  it('a supplier statement: invoice paid at the door, a purchase return, payments and money handed back', async () => {
    const id = (await post('/parties', { name: 'مورد الألبان - جهينة', phone: '01000011111', kind: 'SUPPLIER' })).body.id;
    const p1 = (await post('/purchases', { supplierId: id, paidPiasters: 300000, paySource: 'OUTSIDE', lines: [{ itemId: item, qty: 6, costPiasters: 114000 }] })).body; // 6,840, 3,000 at the door
    await db.purchase.update({ where: { id: p1.id }, data: { at: at(2, 9, 30) } });
    const pay1 = (await post(`/parties/${id}/entry`, { kind: 'PAYMENT', amountPiasters: 200000 })).body;
    await db.partyEntry.update({ where: { id: pay1.id }, data: { at: at(6, 10, 0) } });
    const p2 = (await post('/purchases', { supplierId: id, paidPiasters: 0, lines: [{ itemId: item, qty: 3, costPiasters: 100000 }] })).body; // 3,000 on account
    await db.purchase.update({ where: { id: p2.id }, data: { at: at(9, 11, 15) } });
    const line2 = (await db.purchaseLine.findFirst({ where: { purchaseId: p2.id } }))!;
    const ret = (await post(`/purchases/${p2.number}/return`, { reason: 'بضاعة رجعت', lines: [{ purchaseLineId: line2.id, qty: 1 }] })).body; // 1,000 back
    const dbRet = (await db.purchaseReturn.findFirst({ where: { number: ret.returnNumber } }))!;
    await db.purchaseReturn.update({ where: { id: dbRet.id }, data: { at: at(10, 16, 45) } });
    const refund = (await post(`/parties/${id}/entry`, { kind: 'SUPPLIER_REFUND', amountPiasters: 53000, note: 'رجّع فرق الأسعار' })).body;
    await db.partyEntry.update({ where: { id: refund.id }, data: { at: at(12, 10, 0) } });
    const pay2 = (await post(`/parties/${id}/entry`, { kind: 'PAYMENT', amountPiasters: 6000 })).body;
    await db.partyEntry.update({ where: { id: pay2.id }, data: { at: at(15, 12, 0) } });

    const body = (await request(h).get(`/parties/${id}`).set(auth()).expect(200)).body;
    const last = body.ledger[body.ledger.length - 1];
    expect(last.balancePiasters).toBe(body.remainingPiasters);
    expect(body.closingBalancePiasters).toBe(body.remainingPiasters);
    // the three figures on the screen must add up: what we bought, minus what we paid, is what is left
    expect(body.boughtPiasters - body.paidPiasters).toBe(body.remainingPiasters);
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(`${dir}/supplier.json`, JSON.stringify(body, null, 1));
    // eslint-disable-next-line no-console
    console.log('SUPPLIER', JSON.stringify({ rows: body.ledger.length, remaining: body.remainingPiasters, bought: body.boughtPiasters, paid: body.paidPiasters }));
  });
});
