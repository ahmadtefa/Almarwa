import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * تاب خطة التقسيط في كشف العميل بيعرض أصناف الفاتورة، وأرقامه لازم تطابق إجمالي
 * الفاتورة بالقرش. الشاشة بتقرا من GET /sales/:number، فالتست ده بيقفل الباب على
 * الشكل اللي الشاشة متوقعاه: اسم الصنف، الكمية، السعر، خصم السطر، ونوع الصنف
 * (الموزون سعره بالكيلو وكميته بالجرام)، وخصم الفاتورة — والمجموع ناقص الخصم = الإجمالي.
 */
describe('the invoice behind an instalment plan: what the plan tab reads', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(auth()).send(body);

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "Installment","InstallmentPlan","PartyEntry","SaleReturnLine","SaleReturn","SaleLine","Sale","StockMove","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    await post('/shift/open', { floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('a weighed line and an invoice discount still add up to the invoice total', async () => {
    // 400.00 للكيلو من اللحمة (نوع الصنف WEIGHT) + 500.00 مكرونة، وخصم فاتورة 200.00
    const meat = (await post('/items', { name: 'لحمة بلدي', barcode: '777', pricePiasters: 40000, costPiasters: 30000, unitType: 'WEIGHT' })).body;
    const pasta = (await post('/items', { name: 'مكرونة ٤٠٠ جم', barcode: '778', pricePiasters: 50000, costPiasters: 30000 })).body;
    await post('/stock/receive', { itemId: meat.id, qty: 5000 }).expect(201);
    await post('/stock/receive', { itemId: pasta.id, qty: 10 }).expect(201);
    const party = (await post('/parties', { name: 'حسن الجزار', kind: 'CUSTOMER', phone: '01000000111' })).body.id;

    // 1.5 كجم × 400.00 = 600.00، وواحدة مكرونة 500.00، ناقص خصم فاتورة 200.00 = 900.00
    const sale = (await post('/sales', { partyId: party, discountPiasters: 20000, cashPiasters: 0,
      lines: [{ itemId: meat.id, qty: 1500 }, { itemId: pasta.id, qty: 1 }],
      installments: { count: 3, every: 'MONTH', firstDueAt: new Date(Date.now() + 30 * 86400000).toISOString() } })).body;
    expect(sale.totalPiasters).toBe(90000);

    const invoice = (await request(h).get(`/sales/${sale.number}`).set(auth()).expect(200)).body;
    // الشكل اللي الشاشة بتقراه
    expect(invoice.discountPiasters).toBe(20000);
    expect(invoice.lines.length).toBe(2);
    const line = invoice.lines.find((l: any) => l.item.name === 'لحمة بلدي');
    expect(line.qty).toBe(1500);                       // بالجرام
    expect(line.unitPricePiasters).toBe(40000);        // بالكيلو
    expect(line.item.unitType).toBe('WEIGHT');         // نوع الصنف على الصنف نفسه، مش على السطر
    expect(line.lineDiscountPiasters).toBe(0);

    // نفس الحسبة اللي في الشاشة: مجموع الأصناف ناقص خصم الفاتورة = إجمالي الفاتورة
    const sum = invoice.lines.reduce((a: number, l: any) => {
      const gross = l.item.unitType === 'WEIGHT' ? Math.round((l.unitPricePiasters * l.qty) / 1000) : l.unitPricePiasters * l.qty;
      return a + gross - l.lineDiscountPiasters;
    }, 0);
    expect(sum).toBe(110000);
    expect(sum - invoice.discountPiasters).toBe(invoice.totalPiasters);

    // والخطة نفسها بتحمل رقم الفاتورة اللي الشاشة بتقرا بيه
    const plans = (await request(h).get(`/installments?partyId=${party}`).set(auth()).expect(200)).body;
    expect(plans.length).toBe(1);
    expect(plans[0].saleNumber).toBe(sale.number);
    expect(plans[0].totalPiasters).toBe(invoice.totalPiasters);
  });
});
