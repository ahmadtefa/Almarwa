import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { InstallmentsController, dueDate, schedule } from '../src/installments/installments.controller';
import { SalesController } from '../src/sales/sales.controller';

/** التقسيط من الموديول نفسه: توزيع المبلغ على الشهور، تواريخ الاستحقاق، والتحصيل والتأخير. */
describe('installments module: جدول الأقساط والتحصيل', () => {
  let app: INestApplication, db: PrismaService, inst: InstallmentsController, sales: SalesController;
  let userId = 0, itemId = 0, partyId = 0;
  const req = () => ({ user: { sub: userId, perms: ['sell', 'return', 'reports', 'credit_sale', 'shifts_all', 'cost'] } });
  const inDays = (n: number) => new Date(Date.now() + n * 86400000);

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService); inst = app.get(InstallmentsController); sales = app.get(SalesController);
    await db.$executeRawUnsafe('TRUNCATE "PartyEntry","Party","Installment","InstallmentPlan","SaleReturnLine","SaleReturn","SaleLine","Sale","StockMove","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    userId = (await db.user.findFirst({ where: { username: 'admin' } }))!.id;
    itemId = (await db.item.create({ data: { activityId: 1, name: 'شنطة', pricePiasters: 125000, costPiasters: 100000, stock: 50 } })).id;
    partyId = (await db.party.create({ data: { activityId: 1, name: 'محمود', kind: 'CUSTOMER', phone: '01000000002' } })).id;
    await sales.open({ floatPiasters: 0 }, req());
  });
  afterAll(async () => { await app.close(); });

  it('توزيع المبلغ: كل قسط لأقرب قرش وآخر قسط بياخد الفرق', () => {
    expect(schedule(162500, 6, inDays(30), 'MONTH').map(r => r.amountPiasters)).toEqual([27083, 27083, 27083, 27083, 27083, 27085]);
    expect(schedule(100000, 3, inDays(30), 'MONTH').map(r => r.amountPiasters)).toEqual([33333, 33333, 33334]);
    expect(schedule(100000, 3, inDays(30), 'MONTH').reduce((a, r) => a + r.amountPiasters, 0)).toBe(100000);
    expect(schedule(100, 4, inDays(30), 'MONTH').map(r => r.amountPiasters)).toEqual([25, 25, 25, 25]);
  });

  it('تواريخ الاستحقاق: شهري بيزيد شهر، ونصف شهري ١٥ يوم', () => {
    const first = new Date('2027-01-31T10:00:00');
    const monthly = schedule(30000, 3, first, 'MONTH').map(r => r.dueAt);
    expect(monthly[0].toISOString().slice(0, 10)).toBe('2027-01-31');
    expect(monthly[2].getTime()).toBeGreaterThan(monthly[1].getTime());
    const half = schedule(30000, 3, first, 'HALF_MONTH').map(r => r.dueAt);
    expect(Math.round((half[1].getTime() - half[0].getTime()) / 86400000)).toBe(15);
    expect(Math.round((half[2].getTime() - half[1].getTime()) / 86400000)).toBe(15);
    expect(dueDate(first, 'MONTH', 0).getTime()).toBe(first.getTime());
  });

  it('فاتورة تقسيط: الخطة بتتعمل بأسعار التقسيط والباقي عليها بيتقسم', async () => {
    const s = await sales.create({ lines: [{ itemId, qty: 2, priceList: 'INSTALMENT' }], installmentMonths: 6,
      cashPiasters: 0, partyId, installments: { count: 6, every: 'MONTH', firstDueAt: inDays(30).toISOString() } }, req());
    expect(s.totalPiasters).toBe(325000); // 2 × 1625.00
    const plans = await inst.ofCustomer(String(partyId));
    expect(plans.length).toBe(1);
    const amounts = plans[0].installments.map((i: any) => i.amountPiasters);
    expect(amounts.reduce((a: number, b: number) => a + b, 0)).toBe(325000);
    expect(amounts[0]).toBe(54167); // 3250 ÷ 6 = 541.666 → 541.67
    expect(amounts[5]).toBe(54165);
  });

  it('تحصيل قسط: بيتسجل مدفوع والباقي بيقل', async () => {
    const before = await inst.ofCustomer(String(partyId));
    const open = before[0].installments.find((i: any) => i.paidAt == null)!;
    const res = await inst.pay(open.id, { method: 'CASH', fromDrawer: true }, req());
    expect(res).toBeTruthy();
    const after = await inst.ofCustomer(String(partyId));
    const paid = after[0].installments.find((i: any) => i.id === open.id)!;
    expect(paid.paidAt).toBeTruthy();
    expect(after[0].remainingPiasters).toBe(before[0].remainingPiasters - open.amountPiasters);
  });

  it('القسط المتأخر بيظهر في المتأخرات باسم العميل', async () => {
    const plan = (await inst.ofCustomer(String(partyId)))[0];
    const row = plan.installments.find((i: any) => i.paidAt == null)!;
    await db.installment.update({ where: { id: row.id }, data: { dueAt: inDays(-10) } });
    const late = await inst.overdue();
    const mine = late.find((x: any) => x.partyId === partyId);
    expect(mine).toBeTruthy();
    expect(mine!.partyName).toContain('محمود');
    expect(mine!.daysLate).toBeGreaterThanOrEqual(9);
  });

  it('شاشة التقسيط بتعرض العملاء اللي عليهم أقساط بس', async () => {
    const rows = await inst.customers();
    const mine = rows.rows.find((r: any) => r.partyId === partyId || r.id === partyId);
    expect(mine).toBeTruthy();
    expect(mine.remainingPiasters).toBeGreaterThan(0);
  });
});
