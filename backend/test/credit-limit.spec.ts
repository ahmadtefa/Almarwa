import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * حد الائتمان: اختياري على بطاقة العميل. فاضي = من غير حد وسلوك المحل زي ما هو بالظبط.
 * لو الرصيد + الآجل الجديد عدّى الحد: الفاتورة بتترفض برسالة بتقول الحد والمستخدم والزيادة،
 * والمدير أو المالك بيعدّيها باسمه وكلمة مروره، والموافقة بتتسجل في سجل العمليات.
 */
describe('customer credit limit', () => {
  let app: INestApplication, db: PrismaService, tok = '', itemId = 0, partyId = 0;
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}`, 'x-activity': '1' });
  const sale = (credit: number, extra: any = {}) => request(h()).post('/sales').set(A())
    .send({ lines: [{ itemId, qty: 1 }], cashPiasters: 10_000 - credit, partyId, ...extra });

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "Activity","Counter","Setting","User","AuditLog" RESTART IDENTITY CASCADE');
    for (const t of ['SaleLine', 'Sale', 'StockMove', 'PartyEntry', 'Party', 'ItemUnit', 'ItemImage', 'Item', 'Category', 'Shift', 'Installment', 'InstallmentPlan']) {
      await db.$executeRawUnsafe(`TRUNCATE "${t}" RESTART IDENTITY CASCADE`);
    }
    await db.$executeRawUnsafe(`INSERT INTO "Activity"(name) VALUES ('النشاط الأساسي')`);
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` })
      .send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    await db.setting.createMany({ data: [{ key: 'setupDone', value: '1' }], skipDuplicates: true });
    itemId = (await request(h()).post('/items').set(A()).send({ name: 'شاي', barcode: '701', pricePiasters: 10_000, costPiasters: 6_000 }).expect(201)).body.id;
    await request(h()).post('/stock/receive').set(A()).send({ itemId, qty: 100 }).expect(201);
    partyId = (await request(h()).post('/parties').set(A()).send({ name: 'عميل آجل', kind: 'CUSTOMER', phone: '01000000007' }).expect(201)).body.id;
    await request(h()).post('/shift/open').set(A()).send({ floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('من غير حد: البيع الآجل بيمشي زي ما هو', async () => {
    expect((await sale(6_000).expect(201)).body.creditPiasters).toBe(6_000);
  });

  it('الحد بيتعدّى: الفاتورة بتترفض، والرسالة بتقول الحد والمستخدم والزيادة', async () => {
    await db.party.update({ where: { id: partyId }, data: { creditLimitPiasters: 10_000 } });
    // المستخدم دلوقتي ٦٠٠٠ من ١٠٠٠٠: فاتورة ٦٠٠٠ تانية بتعدّي الحد
    const before = await db.sale.count();
    const r = await sale(6_000);
    expect(r.status).toBe(403);
    const body = JSON.stringify(r.body);
    expect(body).toContain('حد الائتمان');
    expect(body).toContain('الحد 100.00');
    expect(body).toContain('المستخدم 60.00');
    expect(body).toContain('عدّت الحد بـ 20.00');
    expect(await db.sale.count()).toBe(before); // مفيش فاتورة اتسجلت
  });

  it('موافقة المالك بتعدّي الحد وبتتسجل في سجل العمليات', async () => {
    const r = await sale(6_000, { approver: { username: 'admin', password: 'newpass123' } }).expect(201);
    expect(r.body.creditPiasters).toBe(6_000);
    const row = await db.auditLog.findFirst({ where: { action: 'credit_limit_override' } });
    expect(row).toBeTruthy();
    expect(row!.detail).toContain('عدّت الحد بـ');
  });

  it('الحد المرتفع مابيوقفش حاجة، والحد الفاضي بيرجع السلوك القديم', async () => {
    await db.party.update({ where: { id: partyId }, data: { creditLimitPiasters: 10_000_000 } });
    await sale(6_000).expect(201);
    await db.party.update({ where: { id: partyId }, data: { creditLimitPiasters: null } });
    await sale(6_000).expect(201);
  });

  it('المالك بيحط الحد من بطاقة العميل، والقايمة بترجّعه', async () => {
    await request(h()).patch(`/parties/${partyId}`).set(A()).send({ creditLimitPiasters: 250_000 }).expect(200);
    const list = (await request(h()).get('/parties?kind=CUSTOMER').set(A()).expect(200)).body;
    const row = (Array.isArray(list) ? list : list.rows).find((x: any) => x.id === partyId);
    expect(row.creditLimitPiasters).toBe(250_000);
    // فاضي = من غير حد
    await request(h()).patch(`/parties/${partyId}`).set(A()).send({ creditLimitPiasters: null }).expect(200);
    expect((await db.party.findFirst({ where: { id: partyId } }))!.creditLimitPiasters).toBeNull();
  });

  it('حد سالب أو مش رقم بيترفض برسالة فيها الحل', async () => {
    const r = await request(h()).patch(`/parties/${partyId}`).set(A()).send({ creditLimitPiasters: -5 });
    expect(r.status).toBeGreaterThanOrEqual(400);
    expect(JSON.stringify(r.body)).toContain('حد الائتمان غير صحيح');
  });
});
