import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { __testOnlySetDefaultActivity } from '../src/common/activity-context';

/**
 * الخزنة والبنك والتقسيط والجرد واسم القسم: كل نشاط بيشوف بتاعه هو بس.
 *
 * الباج اللي التست ده بيقفله: الموديلات دي ماكانتش في SCOPED في PrismaService، فالقراءة كانت بترجع
 * صفوف كل الأنشطة. محل عنده «سوبر ماركت» و«شنط» كان بيفتح شاشة الخزنة فيلاقي حسابات وحركات النشاط
 * التاني، وقايمة المتأخرات بتجيب عملاء النشاط التاني، وقايمة الجرد بتجيب محاضر مش محله.
 *
 * كل تست بيقارن اللي الشاشة بتوريه باللي في الداتابيز: الصف التاني موجود فعلًا (عدد خام = ٢)
 * لكن مش ظاهر في النشاط الغلط.
 */
describe('activity scoping: money accounts, instalments, stocktakes, brand', () => {
  let app: INestApplication, db: PrismaService, tok = '', A2 = 0;
  const h = () => app.getHttpServer();
  const as = (a: number) => ({ Authorization: `Bearer ${tok}`, 'x-activity': String(a) });
  const rawCount = async (t: string) => Number((((await db.$queryRawUnsafe(`SELECT count(*)::int AS n FROM "${t}"`)) as any[])[0]).n);

  /** a shop of one activity that has: an open till, stock, a customer, and an instalment plan due in the past */
  const shop = async (a: number, barcode: string, phone: string, dueAt: Date) => {
    await request(h()).post('/shift/open').set(as(a)).send({ floatPiasters: 10_000 }).expect(201);
    const item = (await request(h()).post('/items').set(as(a)).send({ name: 'صنف', barcode, pricePiasters: 1000, costPiasters: 600 }).expect(201)).body;
    await request(h()).post('/stock/receive').set(as(a)).send({ itemId: item.id, qty: 10 }).expect(201);
    const party = (await request(h()).post('/parties').set(as(a)).send({ name: 'عميل', kind: 'CUSTOMER', phone }).expect(201)).body;
    const sale = await request(h()).post('/sales').set(as(a)).send({ lines: [{ itemId: item.id, qty: 2 }], cashPiasters: 0, partyId: party.id,
      installments: { count: 2, every: 'MONTH', firstDueAt: dueAt.toISOString() } });
    if (sale.status !== 201) throw new Error(`sale ${sale.status}: ${JSON.stringify(sale.body)}`);
    return { item, party };
  };

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "Activity","Counter","Setting","User","AuditLog" RESTART IDENTITY CASCADE');
    for (const t of ['AccountMove', 'AccountTransfer', 'MoneyAccount', 'Installment', 'InstallmentPlan', 'StocktakeLine', 'Stocktake',
      'ActivityBrand', 'SaleLine', 'Sale', 'StockMove', 'PartyEntry', 'Party', 'ItemUnit', 'ItemImage', 'Item', 'Category', 'Shift']) {
      await db.$executeRawUnsafe(`TRUNCATE "${t}" RESTART IDENTITY CASCADE`);
    }
    await db.$executeRawUnsafe(`INSERT INTO "Activity"(name) VALUES ('النشاط الأساسي')`);
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` })
      .send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    await db.setting.createMany({ data: [{ key: 'setupDone', value: '1' }], skipDuplicates: true });
    A2 = (await request(h()).post('/activities').set(as(1)).send({ name: 'فرع تاني' }).expect(201)).body.activity.id;
  });

  afterAll(async () => { __testOnlySetDefaultActivity(1); await app.close(); });

  it('الخزنة والبنك: حسابات النشاط التاني وحركاته مش ظاهرة في النشاط الأول', async () => {
    const a1 = (await request(h()).get('/accounts').set(as(1)).expect(200)).body.accounts;
    const a2 = (await request(h()).get('/accounts').set(as(A2)).expect(200)).body.accounts;
    expect(a1.length).toBe(2); expect(a2.length).toBe(2);
    const safe1 = a1.find((x: any) => x.type === 'SAFE'), safe2 = a2.find((x: any) => x.type === 'SAFE');
    expect(a1.some((x: any) => x.id === safe2.id)).toBe(false);
    await request(h()).post(`/accounts/${safe1.id}/move`).set(as(1)).send({ direction: 'IN', amountPiasters: 100_000, reason: 'إيداع' }).expect(201);
    await request(h()).post(`/accounts/${safe2.id}/move`).set(as(A2)).send({ direction: 'IN', amountPiasters: 500_000, reason: 'إيداع' }).expect(201);
    // الأربعة حسابات موجودين فعلًا في الداتابيز: ٢ لكل نشاط
    expect(await rawCount('MoneyAccount')).toBe(4);
    expect(await rawCount('AccountMove')).toBe(2);
    const after1 = (await request(h()).get('/accounts').set(as(1)).expect(200)).body.accounts;
    const after2 = (await request(h()).get('/accounts').set(as(A2)).expect(200)).body.accounts;
    // الرصيد والحركة بتاعة النشاط نفسه بس
    expect(after1.find((x: any) => x.id === safe1.id).balancePiasters).toBe(100_000);
    expect(after1.find((x: any) => x.id === safe1.id).inPiasters).toBe(100_000);
    expect(after2.find((x: any) => x.id === safe2.id).balancePiasters).toBe(500_000);
    // تحويل في النشاط التاني مش ظاهر في كشف تحويلات الأول
    const bank2 = a2.find((x: any) => x.type === 'BANK');
    await request(h()).post('/accounts/transfer').set(as(A2)).send({ fromAccountId: safe2.id, toAccountId: bank2.id, amountPiasters: 20_000, reason: 'توريد' }).expect(201);
    expect((await request(h()).get('/accounts/transfers').set(as(1)).expect(200)).body.transfers.length).toBe(0);
    expect((await request(h()).get('/accounts/transfers').set(as(A2)).expect(200)).body.transfers.length).toBe(1);
  });

  it('التقسيط: المتأخرات بتاعة النشاط التاني مش ظاهرة في النشاط الأول', async () => {
    // خطة النشاط الأول مستحقة بعد شهر، وخطة النشاط التاني متأخرة من أسبوع
    const one = await shop(1, '801', '01000000001', new Date(Date.now() + 30 * 86400_000));
    await shop(A2, '802', '01000000002', new Date(Date.now() - 7 * 86400_000));
    expect(await rawCount('InstallmentPlan')).toBe(2);
    const overdue = (await request(h()).get('/installments/overdue').set(as(1)).expect(200)).body;
    expect(overdue.length).toBe(0);
    const mine = (await request(h()).get('/installments?partyId=' + one.party.id).set(as(1)).expect(200)).body;
    expect(mine.length).toBe(1);
    // والنشاط التاني بيشوف متأخراته هو
    const overdue2 = (await request(h()).get('/installments/overdue').set(as(A2)).expect(200)).body;
    expect(overdue2.length).toBe(1); // القسط الأول بس اللي فات ميعاده
  });

  it('الجرد: محضر النشاط التاني مش في قايمة النشاط الأول', async () => {
    const st1 = (await request(h()).post('/stocktakes').set(as(1)).send({ note: 'جرد أول' }).expect(201)).body;
    const st2 = (await request(h()).post('/stocktakes').set(as(A2)).send({ note: 'جرد تاني' }).expect(201)).body;
    expect(await rawCount('Stocktake')).toBe(2);
    const list1 = (await request(h()).get('/stocktakes').set(as(1)).expect(200)).body;
    const rows1 = Array.isArray(list1) ? list1 : (list1.rows ?? list1.stocktakes ?? []);
    expect(rows1.length).toBe(1);
    expect(rows1[0].number).toBe(st1.number);
    const list2 = (await request(h()).get('/stocktakes').set(as(A2)).expect(200)).body;
    const rows2 = Array.isArray(list2) ? list2 : (list2.rows ?? list2.stocktakes ?? []);
    expect(rows2.length).toBe(1);
    expect(rows2[0].number).toBe(st2.number);
  });

  it('اسم ولوجو القسم: كل نشاط بيقرا اسمه هو', async () => {
    await request(h()).put('/settings/branding').set(as(1)).send({ activityId: 1, name: 'قسم أول' }).expect(200);
    await request(h()).put('/settings/branding').set(as(A2)).send({ activityId: A2, name: 'قسم تاني' }).expect(200);
    expect(await rawCount('ActivityBrand')).toBe(2);
    expect((await request(h()).get('/settings/branding').set(as(1)).expect(200)).body.name).toBe('قسم أول');
    expect((await request(h()).get('/settings/branding').set(as(A2)).expect(200)).body.name).toBe('قسم تاني');
  });
});
