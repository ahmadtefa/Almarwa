import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * كشف حساب كامل لكل عميل في نداء واحد: بيانات العميل (كود/تليفون/عنوان)، فواتيره بالمدفوع والباقي،
 * دفعاته بتاريخها، وأقساطه. الأرقام لازم تكون نفس أرقام كشف الحساب اللي على الشاشة، مش حساب تاني:
 * الإجماليات بتيجي من نفس balanceOf، والتفصيل من نفس الجداول.
 */
describe('customer statements: one call, every customer, the numbers the screen shows', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '', itemId = 0;
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(auth()).send(body);
  const get = (url: string) => request(h).get(url).set(auth());
  const inDays = (n: number) => new Date(Date.now() + n * 86400000).toISOString();

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "Installment","InstallmentPlan","AuditLog","PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","LoyaltyReset","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    itemId = (await post('/items', { name: 'سكر كيلو', barcode: '333', pricePiasters: 10000, costPiasters: 8000 })).body.id;
    await post('/stock/receive', { itemId, qty: 1000 }).expect(201);
    await post('/shift/open', { floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  const statements = async (q = '') => (await get(`/parties/statements${q}`).expect(200)).body.rows;

  it('a customer keeps his code and address, and they come back on the statement', async () => {
    const c = (await post('/parties', { name: 'أحمد عبد الرحمن', phone: '01001234567', kind: 'CUSTOMER',
      code: 'C-1042', address: 'شارع الجمهورية، المنيا' })).body;
    expect(c.code).toBe('C-1042');
    expect(c.address).toBe('شارع الجمهورية، المنيا');

    const row = (await statements(`?ids=${c.id}`))[0];
    expect(row.code).toBe('C-1042');
    expect(row.address).toBe('شارع الجمهورية، المنيا');

    // وتعديلهم بيحفظ
    await request(h).patch(`/parties/${c.id}`).set(auth()).send({ code: 'C-1043', address: 'شارع طه حسين' }).expect(200);
    expect((await statements(`?ids=${c.id}`))[0].code).toBe('C-1043');
    // والفاضي بيرجع شرطة على الورق، مش نص
    await request(h).patch(`/parties/${c.id}`).set(auth()).send({ code: '  ', address: '' }).expect(200);
    const empty = (await statements(`?ids=${c.id}`))[0];
    expect(empty.code).toBe('');
    expect(empty.address).toBe('');
  });

  it('his invoices, his payments and his instalments come out in one row, with the screen\'s totals', async () => {
    const c = (await post('/parties', { name: 'منى صابر', phone: '01000000099', kind: 'CUSTOMER' })).body.id;

    // رصيد أول المدة من الدفاتر القديمة: ٤٠٠ جنيه
    await post(`/parties/${c}/entry`, { kind: 'OPENING', amountPiasters: 40000, note: 'رصيد من البرنامج القديم' }).expect(201);
    // فاتورة ٥٠٠، مدفوع عندها ٢٠٠، فالباقي منها ٣٠٠
    const cash = (await post('/sales', { partyId: c, lines: [{ itemId, qty: 5 }], cashPiasters: 20000 })).body;
    // وفاتورة تقسيط: ٣٠٠ مقدماً منها ١٠٠، فالباقي ٢٠٠ على ٤ أقساط
    const inst = (await post('/sales', { partyId: c, lines: [{ itemId, qty: 3 }], cashPiasters: 10000,
      installments: { count: 4, every: 'MONTH', firstDueAt: inDays(30) } })).body;
    // ودفعة ١٥٠ كاش، ودفعة ٥٠ كارت اتعكست
    await post(`/parties/${c}/entry`, { kind: 'PAYMENT', amountPiasters: 15000, method: 'CASH', note: 'دفعة أولى' }).expect(201);
    const wrong = (await post(`/parties/${c}/entry`, { kind: 'PAYMENT', amountPiasters: 5000, method: 'CARD' })).body;
    await post(`/parties/${c}/entry/${wrong.id}/reverse`, { reason: 'اتسجلت بالغلط' }).expect(201);

    const row = (await statements(`?ids=${c}`))[0];
    const screen = (await get(`/parties/${c}`).expect(200)).body;

    // نفس أرقام الشاشة بالحرف
    expect(row.boughtPiasters).toBe(screen.boughtPiasters);
    expect(row.paidPiasters).toBe(screen.paidPiasters);
    expect(row.remainingPiasters).toBe(screen.remainingPiasters);
    expect(row.openingPiasters).toBe(40000);
    expect(row.boughtPiasters).toBe(50000 + 30000); // ٨٠٠ جنيه فواتير

    // الفواتير: الإجمالي، المدفوع عندها، والباقي منها
    // الفواتير بتيجي من balanceOf زي الشاشة (الأحدث الأول)، فبنقراها برقمها مش بترتيبها
    expect(row.invoices.map((i: any) => i.number).sort()).toEqual([cash.number, inst.number].sort());
    const first = row.invoices.find((i: any) => i.number === cash.number);
    const second = row.invoices.find((i: any) => i.number === inst.number);
    expect(first.totalPiasters).toBe(50000);
    expect(first.paidPiasters).toBe(20000);
    expect(first.remainingPiasters).toBe(30000);
    expect(second.totalPiasters).toBe(30000);
    expect(second.paidPiasters).toBe(10000);
    expect(second.remainingPiasters).toBe(20000);

    // الدفعات: الاتنين موجودين، والمعكوسة مكتوب عليها معكوسة (الدفعة مبتتمسحش)
    expect(row.payments.length).toBe(2);
    expect(row.payments[0].amountPiasters).toBe(15000);
    expect(row.payments[0].method).toBe('CASH');
    expect(row.payments[0].note).toBe('دفعة أولى');
    expect(row.payments[0].reversed).toBe(false);
    expect(row.payments[1].amountPiasters).toBe(5000);
    expect(row.payments[1].method).toBe('CARD');
    expect(row.payments[1].reversed).toBe(true);

    // الأقساط: خطة واحدة على فاتورة التقسيط، بأربع أقساط
    expect(row.plans.length).toBe(1);
    expect(row.plans[0].saleNumber).toBe(inst.number);
    expect(row.plans[0].count).toBe(4);
    expect(row.plans[0].downPiasters).toBe(10000);
    expect(row.plans[0].installments.length).toBe(4);
    expect(row.plans[0].installments.map((i: any) => i.amountPiasters)).toEqual([5000, 5000, 5000, 5000]);
    expect(row.plans[0].installments[0].seq).toBe(1);
  });

  it('a return takes its part off the invoice, so the paper and the account agree', async () => {
    const c = (await post('/parties', { name: 'سيد التاجر', phone: '01000000077', kind: 'CUSTOMER' })).body.id;
    const s = (await post('/sales', { partyId: c, lines: [{ itemId, qty: 4 }], cashPiasters: 0 })).body; // ٤٠٠ كلها آجل
    const line = (await db.sale.findFirst({ where: { number: s.number }, include: { lines: true } }))!.lines[0];
    await post(`/sales/${s.number}/return`, { lines: [{ saleLineId: line.id, qty: 1 }], reason: 'عيب', method: 'SAME' }).expect(201);

    const row = (await statements(`?ids=${c}`))[0];
    const screen = (await get(`/parties/${c}`).expect(200)).body;
    expect(row.remainingPiasters).toBe(screen.remainingPiasters);
    expect(row.invoices[0].totalPiasters).toBe(40000);
    // اللي اترد كان ١٠٠ من اللي على الحساب، فالباقي من الفاتورة ٣٠٠
    expect(row.invoices[0].remainingPiasters).toBe(30000);
    expect(row.invoices[0].returnedPiasters).toBe(10000);
    expect(row.boughtPiasters).toBe(30000);
  });

  it('without ids it lists every active customer, and a customer with nothing gets an empty row, not an error', async () => {
    const all = await statements();
    expect(all.length).toBeGreaterThanOrEqual(3);
    expect(all.map((r: any) => r.name)).toContain('منى صابر');
    const blank = (await post('/parties', { name: 'عميل جديد فاضي', kind: 'CUSTOMER' })).body.id;
    const row = (await statements(`?ids=${blank}`))[0];
    expect(row.invoices).toEqual([]);
    expect(row.payments).toEqual([]);
    expect(row.plans).toEqual([]);
    expect(row.boughtPiasters).toBe(0);
    expect(row.remainingPiasters).toBe(0);
  });

  it('a supplier is not a customer statement: they are not in this list', async () => {
    const sup = (await post('/parties', { name: 'مورد الزيوت', kind: 'SUPPLIER' })).body.id;
    const all = await statements();
    expect(all.map((r: any) => r.id)).not.toContain(sup);
  });

  it('the customer name still opens by id: «statements» is a route of its own, not a customer called that', async () => {
    const c = (await post('/parties', { name: 'هدى محمد', phone: '01000000055', kind: 'CUSTOMER' })).body.id;
    await get(`/parties/${c}`).expect(200);
    expect(Array.isArray(await statements(`?ids=${c}`))).toBe(true);
  });

  it('الأقساط المتخزنة ما بتتغيّرش لما إعدادات التقسيط تتغيّر بعد كده (لا في الشاشة ولا على الورق)', async () => {
    const c = (await post('/parties', { name: 'عميل أقساط قديمة', phone: '01000000111', kind: 'CUSTOMER' })).body.id;
    await post('/sales', { partyId: c, lines: [{ itemId, qty: 6 }], cashPiasters: 10000,
      installments: { count: 6, every: 'MONTH', firstDueAt: inDays(30) } }).expect(201);
    const before = (await get(`/parties/${c}`).expect(200)).body.invoices[0].plan.installments
      .map((i: any) => [i.seq, i.dueAt, i.amountPiasters]);
    expect(before.length).toBe(6);

    // الإعدادات بتتغيّر بعد ما الخطة اتخزنت: نسبة التقسيط لكل شهر، وعدد الشهور الافتراضي، وعدد شهور جديد
    await request(h).put('/settings').set(auth()).send({ marginInstMonthlyPct: '40', instDefaultMonths: '3' }).expect(200);

    // الشاشة: نفس المبالغ ونفس التواريخ بالحرف
    const after = (await get(`/parties/${c}`).expect(200)).body.invoices[0].plan.installments
      .map((i: any) => [i.seq, i.dueAt, i.amountPiasters]);
    expect(after).toEqual(before);

    // والورق: نفس السطور اللي في /parties/statements (منها بيتبني الـPDF)
    const paper = (await statements(`?ids=${c}`))[0].plans[0].installments
      .map((i: any) => [i.seq, i.dueAt, i.amountPiasters]);
    expect(paper).toEqual(before);
  });
});
