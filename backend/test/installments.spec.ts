import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * التقسيط: الباقي بعد المقدم بيتقسم على أقساط على حساب العميل، والقسط المتأخر يطلع في التنبيهات،
 * وتحصيل القسط بيتسجل دفعة عادية كاش أو كارت، والكارت عمره ما بيلمس الدرج.
 */
describe('instalments', () => {
  let app: INestApplication, db: PrismaService, h: any;
  let owner = '', partyId = 0, itemId = 0;
  const A = (t: string) => ({ Authorization: `Bearer ${t}` });
  const login = async (u: string, p: string) => {
    const l = await request(h).post('/auth/login').send({ username: u, password: p }).expect(201);
    if (l.body.mustChangePassword) await request(h).post('/auth/change-password').set(A(l.body.token)).send({ oldPassword: p, newPassword: p + 'x' }).expect(201);
    return (await request(h).post('/auth/login').send({ username: u, password: p + (l.body.mustChangePassword ? 'x' : '') })).body.token as string;
  };
  const inDays = (n: number) => new Date(Date.now() + n * 86400000).toISOString();

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "Installment","InstallmentPlan","AuditLog","PartyEntry","SaleReturnLine","SaleReturn","SaleLine","Sale","StockMove","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    owner = await login('admin', 'admin1234');
    itemId = (await request(h).post('/items').set(A(owner)).send({ name: 'شنطة', pricePiasters: 30000, costPiasters: 20000 })).body.id;
    await request(h).post('/stock/receive').set(A(owner)).send({ itemId, qty: 50 }).expect(201);
    partyId = (await request(h).post('/parties').set(A(owner)).send({ name: 'علي حسن', kind: 'CUSTOMER', phone: '01000000001' })).body.id;
    await request(h).post('/shift/open').set(A(owner)).send({ floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('a short payment with no customer is refused, and the message says to pick one', async () => {
    const r = await request(h).post('/sales').set(A(owner)).send({ lines: [{ itemId, qty: 1 }], cashPiasters: 10000 });
    expect(r.status).toBe(400);
    expect(r.body.message).toContain('عميل');
  });

  it('the rest after the down payment is split into a schedule on the customer', async () => {
    const s = await request(h).post('/sales').set(A(owner)).send({ lines: [{ itemId, qty: 1 }], cashPiasters: 10000, partyId,
      installments: { count: 4, every: 'MONTH', firstDueAt: inDays(30) } }).expect(201);
    expect(s.body.creditPiasters).toBe(20000);
    const plans = await request(h).get(`/installments?partyId=${partyId}`).set(A(owner)).expect(200);
    expect(plans.body.length).toBe(1);
    expect(plans.body[0].count).toBe(4);
    expect(plans.body[0].downPiasters).toBe(10000);
    const sum = plans.body[0].installments.reduce((a: number, i: any) => a + i.amountPiasters, 0);
    expect(sum).toBe(20000);
    expect(plans.body[0].installments.map((i: any) => i.amountPiasters)).toEqual([5000, 5000, 5000, 5000]);
  });

  it('a late instalment shows in the alerts with the customer name and the amount', async () => {
    const plan = (await request(h).get(`/installments?partyId=${partyId}`).set(A(owner)).expect(200)).body[0];
    await db.installment.update({ where: { id: plan.installments[0].id }, data: { dueAt: new Date(Date.now() - 3 * 86400000) } });
    const late = await request(h).get('/installments/overdue').set(A(owner)).expect(200);
    expect(late.body.length).toBe(1);
    expect(late.body[0].partyName).toBe('علي حسن');
    expect(late.body[0].amountPiasters).toBe(5000);
    expect(late.body[0].daysLate).toBeGreaterThanOrEqual(2);
    const alerts = await request(h).get('/alerts').set(A(owner)).expect(200);
    expect(alerts.body.counts.installment).toBe(1);
    const row = alerts.body.rows.find((r: any) => r.kind === 'INSTALLMENT');
    expect(row.partyName).toBe('علي حسن');
    expect(row.amountPiasters).toBe(5000);
  });

  it('collecting it is a normal payment: card never touches the drawer, and the alert closes', async () => {
    const late = (await request(h).get('/installments/overdue').set(A(owner)).expect(200)).body;
    const paid = await request(h).post(`/installments/${late[0].id}/pay`).set(A(owner)).send({ method: 'CARD' }).expect(201);
    expect(paid.body.installment.paidAt).not.toBeNull();
    expect(paid.body.entry.method).toBe('CARD');
    expect(paid.body.entry.drawerPiasters).toBe(0);
    expect((await request(h).get('/installments/overdue').set(A(owner)).expect(200)).body.length).toBe(0);
    expect((await request(h).get('/alerts').set(A(owner)).expect(200)).body.counts.installment).toBe(0);
  });

  it('the statement header and the plans are one number, and a collected instalment moves both together', async () => {
    // A customer of his own, so the figures below are his alone: 300 sale, 100
    // down at the door, 200 left on a four-instalment plan.
    const c = (await request(h).post('/parties').set(A(owner)).send({ name: 'هدى كامل', kind: 'CUSTOMER', phone: '01000000009' })).body.id;
    const sale = (await request(h).post('/sales').set(A(owner)).send({ lines: [{ itemId, qty: 1 }], cashPiasters: 10000, partyId: c,
      installments: { count: 4, every: 'MONTH', firstDueAt: inDays(30) } })).body;
    expect(sale.creditPiasters).toBe(20000);
    const plansOf = async () => (await request(h).get(`/installments?partyId=${c}`).set(A(owner)).expect(200)).body;
    const statement = async () => (await request(h).get(`/parties/${c}`).set(A(owner)).expect(200)).body;
    const plansLeft = (plans: any[]) => plans.reduce((a: number, p: any) => a + p.remainingPiasters, 0);

    const s1 = await statement();
    // «المتبقي» at the top of the statement IS the sum of what the plans still
    // have in them - the header is not a second calculation beside the plans.
    expect(plansLeft(await plansOf())).toBe(s1.remainingPiasters);
    expect(s1.boughtPiasters - s1.paidPiasters).toBe(s1.remainingPiasters);
    // and the plans add back up to the credit the invoice wrote, to the piaster
    const allInstalments = (await plansOf()).reduce((a: number, p: any) => a + p.installments.reduce((x: number, i: any) => x + i.amountPiasters, 0), 0);
    expect(allInstalments).toBe(sale.creditPiasters);

    // collecting one instalment moves the header and the plans together, never one without the other
    const first = (await plansOf())[0].installments[0];
    await request(h).post(`/installments/${first.id}/pay`).set(A(owner)).send({ method: 'CARD' }).expect(201);
    const s2 = await statement();
    const plans2 = await plansOf();
    expect(plansLeft(plans2)).toBe(s1.remainingPiasters - first.amountPiasters);
    expect(s2.remainingPiasters).toBe(plansLeft(plans2));
    expect(s2.boughtPiasters - s2.paidPiasters).toBe(s2.remainingPiasters);
    expect(s2.closingBalancePiasters).toBe(s2.remainingPiasters);
  });

  it('a cash collection goes into the open shift drawer and is marked cash', async () => {
    const e = await request(h).post(`/parties/${partyId}/entry`).set(A(owner)).send({ kind: 'PAYMENT', amountPiasters: 5000, method: 'CASH', fromDrawer: true }).expect(201);
    expect(e.body.method).toBe('CASH');
    expect(e.body.drawerPiasters).toBe(5000);
    const card = await request(h).post(`/parties/${partyId}/entry`).set(A(owner)).send({ kind: 'PAYMENT', amountPiasters: 5000, method: 'CARD' }).expect(201);
    expect(card.body.method).toBe('CARD');
    expect(card.body.drawerPiasters).toBe(0);
  });
});
