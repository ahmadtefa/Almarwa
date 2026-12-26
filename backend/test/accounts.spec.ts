import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * الخزنة والبنك: رصيد ماينزلش تحت الصفر، التحويل بين حسابين مايلمسش الربح ولا المصروفات،
 * وقفل الوردية بيودّع الكاش والفيزا مرة واحدة بس.
 */
describe('accounts: safe and bank', () => {
  let app: INestApplication, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const h = () => app.getHttpServer();
  const get = (p: string) => request(h()).get(p).set(auth());
  const post = (p: string, body: any = {}) => request(h()).post(p).set(auth()).send(body);

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    await app.get(PrismaService).$executeRawUnsafe('TRUNCATE "AccountMove","AccountTransfer","MoneyAccount","PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
  });
  afterAll(async () => { await app.close(); });

  // تقرير الفلوس بيقرأ يوم واحد افتراضيًا (النهارده)، فتاريخ التحويل لازم يكون النهارده.
  // التاريخ الثابت كان بيخلي التست يعدّي يوم ويفشل تاني يوم من غير أي تغيير في الكود.
  const todayKey = () => { const d = new Date(); const p = (n: number) => String(n).padStart(2, '0'); return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`; };
  const safe = async () => (await get('/accounts').expect(200)).body.accounts.find((a: any) => a.type === 'SAFE');
  const bank = async () => (await get('/accounts').expect(200)).body.accounts.find((a: any) => a.type === 'BANK');

  it('الخزنة والبنك بيتعملوا لوحدهم برصيد صفر، والإيداع بيزوّد الرصيد', async () => {
    const r = await get('/accounts').expect(200);
    expect(r.body.accounts.map((a: any) => a.type).sort()).toEqual(['BANK', 'SAFE']);
    expect(r.body.accounts.every((a: any) => a.balancePiasters === 0)).toBe(true);
    const s = await safe();
    await post(`/accounts/${s.id}/move`, { direction: 'IN', amountPiasters: 100000, reason: 'رصيد افتتاحي' }).expect(201);
    expect((await safe()).balancePiasters).toBe(100000);
  });

  it('الرصيد ماينزلش تحت الصفر: السحب الأكبر من الرصيد بيترفض والحركة مابتتسجلش', async () => {
    const s = await safe();
    const before = (await get(`/accounts/${s.id}/moves`).expect(200)).body.moves.length;
    const r = await post(`/accounts/${s.id}/move`, { direction: 'OUT', amountPiasters: 250000, reason: 'سحب كبير' }).expect(409);
    expect(r.body.message).toContain('مش كفاية');
    expect(r.body.message).toContain('الناقص');
    expect((await safe()).balancePiasters).toBe(100000);
    expect((await get(`/accounts/${s.id}/moves`).expect(200)).body.moves.length).toBe(before);
  });

  it('فاتورة شراء من الخزنة: المبلغ ينزل من الرصيد، ولو الرصيد مش كفاية الفاتورة مابتتحفظش', async () => {
    const item = (await post('/items', { name: 'سكر', pricePiasters: 1000 }).expect(201)).body;
    const s = await safe();
    const okBuy = await post('/purchases', { supplierId: null, paidPiasters: 40000, paidFromAccountId: s.id, lines: [{ itemId: item.id, qty: 10, costPiasters: 4000 }] }).expect(201);
    expect(okBuy.body.paySource).toBe('ACCOUNT');
    expect((await safe()).balancePiasters).toBe(60000);

    const purchasesBefore = (await get('/purchases?limit=100').expect(200)).body.length;
    // ٣٠ × ٤٠٠٠ = ١٢٠,٠٠٠ مدفوعة كلها والرصيد ٦٠,٠٠٠: الرصيد مش كفاية
    const bad = await post('/purchases', { paidPiasters: 120000, paidFromAccountId: s.id, lines: [{ itemId: item.id, qty: 30, costPiasters: 4000 }] }).expect(409);
    expect(bad.body.message).toContain('مش كفاية');
    expect((await safe()).balancePiasters).toBe(60000);
    expect((await get('/purchases?limit=100').expect(200)).body.length).toBe(purchasesBefore);
  });

  it('المصروف من الخزنة والدرج: كل مصروف بيتحسب مرة واحدة على مصدره', async () => {
    const s = await safe();
    const cats = await get('/expenses/categories').expect(200);
    const catId = cats.body[0].id;
    await post('/shift/open', { floatPiasters: 100000 }).expect(201); // فكة في الدرج عشان مصروف الدرج ماينزّلوش تحت الصفر
    await post('/expenses', { categoryId: catId, amountPiasters: 10000, paidFromAccountId: s.id, note: 'كهرباء' }).expect(201);
    await post('/expenses', { categoryId: catId, amountPiasters: 5000, fromDrawer: true, note: 'مواصلات' }).expect(201);
    expect((await safe()).balancePiasters).toBe(50000);
    const rep = await get('/expenses').expect(200);
    expect(rep.body.totalPiasters).toBe(15000);
    const bySource = new Map(rep.body.bySource.map((x: any) => [x.source, x.piasters]));
    expect(bySource.get(s.name)).toBe(10000);
    expect(bySource.get('من الدرج')).toBe(5000);
    expect([...bySource.values()].reduce((a: number, b: any) => a + b, 0)).toBe(15000); // مفيش حساب مزدوج
  });

  it('تحويل بين حسابين: طرفين مربوطين، المصدر ماينزلش تحت الصفر، ومابيلمسش ربح ولا مصروفات', async () => {
    const s = await safe(), b = await bank();
    const profitBefore = (await get('/reports/daily').expect(200)).body.profitEstimatePiasters;
    const expensesBefore = (await get('/expenses').expect(200)).body.totalPiasters;

    await post('/accounts/transfer', { fromAccountId: s.id, toAccountId: b.id, amountPiasters: 20000, reason: 'توريد للبنك', date: todayKey() }).expect(201);
    expect((await safe()).balancePiasters).toBe(30000);
    expect((await bank()).balancePiasters).toBe(20000);

    // الطرفين مربوطين ببعض في نفس المستند
    const bMoves = (await get(`/accounts/${b.id}/moves`).expect(200)).body.moves;
    const sMoves = (await get(`/accounts/${s.id}/moves`).expect(200)).body.moves;
    const inMove = bMoves.find((m: any) => m.refType === 'TRANSFER');
    const outMove = sMoves.find((m: any) => m.refType === 'TRANSFER');
    expect(inMove.transferId).toBe(outMove.transferId);
    expect(inMove.kind).toBe('IN');
    expect(outMove.kind).toBe('OUT');

    // التحويل مش مصروف ولا إيراد: الربح والمصروفات زي ما هما
    expect((await get('/reports/daily').expect(200)).body.profitEstimatePiasters).toBe(profitBefore);
    expect((await get('/expenses').expect(200)).body.totalPiasters).toBe(expensesBefore);
    // وفي تقرير الفلوس بيتعرض لوحده، ومش داخل في الإيداع/السحب
    const money = (await get('/reports/money').expect(200)).body;
    expect(money.period.transferPiasters).toBe(20000);
    // الإيداع/السحب في التقرير مالهمش علاقة بالتحويل: سحب الخزنة كله من الشراء والمصروف بس
    expect(money.accounts.find((a: any) => a.id === s.id).outPiasters).toBe(50000);
    expect(money.accounts.find((a: any) => a.id === s.id).transferOutPiasters).toBe(20000);
    expect(money.accounts.find((a: any) => a.id === b.id).inPiasters).toBe(0);
    expect(money.accounts.find((a: any) => a.id === b.id).transferInPiasters).toBe(20000);
    expect(money.cash.safePiasters + money.cash.bankPiasters).toBe(50000);

    // المصدر ماينزلش تحت الصفر
    const bad = await post('/accounts/transfer', { fromAccountId: b.id, toAccountId: s.id, amountPiasters: 25000, reason: 'رجوع' }).expect(409);
    expect(bad.body.message).toContain('مش كفاية');
    expect((await bank()).balancePiasters).toBe(20000);
  });

  it('قفل الوردية بيودّع الكاش في الخزنة والفيزا في البنك مرة واحدة', async () => {
    const item = (await get('/items?limit=10').expect(200)).body[0];
    await post('/shift/open', { floatPiasters: 0 }); // لو وردية مفتوحة بالفعل، النداء بيترفض ومش مشكلة
    await post('/sales', { lines: [{ itemId: item.id, qty: 1 }], cashPiasters: 400, cardPiasters: 600 }).expect(201);
    const s = await safe(), b = await bank();
    const safeBefore = s.balancePiasters, bankBefore = b.balancePiasters;

    const summary = (await get('/shift/summary').expect(200)).body;
    const counted = summary?.expectedPiasters;
    await post('/shift/close', { countedPiasters: counted }).expect(201);

    // الكاش اللي اتعد في الدرج -> الخزنة، والفيزا -> البنك
    expect((await safe()).balancePiasters).toBe(safeBefore + counted);
    expect((await bank()).balancePiasters).toBe(bankBefore + 600);
    const sMoves = (await get(`/accounts/${s.id}/moves`).expect(200)).body.moves.filter((m: any) => m.refType === 'SHIFT_CLOSE');
    expect(sMoves.length).toBe(1);
    expect(sMoves[0].reason).toContain('وردية');
  });

  it('الخزنة والبنك اللي بيتودع فيهم عند القفل بيتحددوا من الإعدادات، والاختيار بيتنفّذ', async () => {
    // خزنة تانية وحساب بنكي تاني: القفل لازم يودع في اللي اتختار مش في الأول
    const secondSafe = (await post('/accounts', { type: 'SAFE', name: 'خزنة الفرع' }).expect(201)).body;
    const secondBank = (await post('/accounts', { type: 'BANK', name: 'بنك القاهرة' }).expect(201)).body;
    await request(h()).put('/settings').set(auth()).send({ shiftCloseSafeId: String(secondSafe.id), shiftCloseBankId: String(secondBank.id) }).expect(200);
    const saved = (await get('/settings').expect(200)).body;
    expect(String(saved.shiftCloseSafeId)).toBe(String(secondSafe.id));
    expect(String(saved.shiftCloseBankId)).toBe(String(secondBank.id));

    const item = (await get('/items?limit=10').expect(200)).body[0];
    await post('/shift/open', { floatPiasters: 0 }).expect(201);
    await post('/sales', { lines: [{ itemId: item.id, qty: 1 }], cashPiasters: 700, cardPiasters: 300 }).expect(201);
    const summary = (await get('/shift/summary').expect(200)).body;
    const first = await safe();
    const firstBefore = first.balancePiasters;
    await post('/shift/close', { countedPiasters: summary.expectedPiasters }).expect(201);

    const second = (await get('/accounts').expect(200)).body.accounts.find((a: any) => a.id === secondSafe.id);
    const bank2 = (await get('/accounts').expect(200)).body.accounts.find((a: any) => a.id === secondBank.id);
    expect(second.balancePiasters).toBe(summary.expectedPiasters); // الخزنة المختارة
    expect(bank2.balancePiasters).toBe(300); // الحساب البنكي المختار
    expect((await safe()).balancePiasters).toBe(firstBefore); // والخزنة الأولى مالمستهاش
  });

  it('اختيار حساب مش موجود أو من نوع غلط بيترفض', async () => {
    const b = await bank();
    const bad = await request(h()).put('/settings').set(auth()).send({ shiftCloseSafeId: String(b.id) }).expect(400);
    expect(bad.body.message).toContain('مش موجود');
  });

  it('حذف حساب عليه حركات بيترفض، وتغيير الاسم مايكسرش ربط الحركات', async () => {
    const s = await safe();
    const del = await request(h()).delete(`/accounts/${s.id}`).set(auth()).expect(409);
    expect(del.body.message).toContain('حركة');
    const before = (await get(`/accounts/${s.id}/moves`).expect(200)).body.moves.length;
    await request(h()).put(`/accounts/${s.id}`).set(auth()).send({ name: 'خزنة المحل' }).expect(200);
    const after = await get(`/accounts/${s.id}/moves`).expect(200);
    expect(after.body.name).toBe('خزنة المحل');
    expect(after.body.moves.length).toBe(before); // الحركات زي ما هي، مربوطة برقم الحساب
  });
});
