import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { SalesController } from '../src/sales/sales.controller';

/**
 * البيع والدفع من الموديول نفسه (من غير HTTP): كاش وكارت مع بعض، الباقي على عميل،
 * الإلغاء بيرجّع المخزون، وقوايم الفواتير بالتاريخ والرقم.
 */
describe('sales module: البيع والدفع', () => {
  let app: INestApplication, db: PrismaService, ctl: SalesController, userId = 0, itemId = 0, customerId = 0;
  const me = (perms: string[] = ['sell', 'return', 'void_inv', 'reports', 'shifts_all', 'cost', 'credit_sale']) => ({ user: { sub: userId, perms } });
  const req = (perms?: string[]) => me(perms);

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService); ctl = app.get(SalesController);
    await db.$executeRawUnsafe('TRUNCATE "PartyEntry","Party","Installment","InstallmentPlan","SaleReturnLine","SaleReturn","SaleLine","Sale","StockMove","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const admin = await db.user.findFirst({ where: { username: 'admin' } });
    userId = admin!.id;
    const it = await db.item.create({ data: { activityId: 1, name: 'شاي', pricePiasters: 1000, costPiasters: 700, stock: 20 } });
    itemId = it.id;
    customerId = (await db.party.create({ data: { activityId: 1, name: 'عميل نقدي', kind: 'CUSTOMER', phone: '01000000077' } as any })).id;
    await ctl.open({ floatPiasters: 0 }, req());
  });
  afterAll(async () => { await app.close(); });

  it('كاش وكارت في نفس الفاتورة: كل نوع بيتسجل لوحده والباقي صفر', async () => {
    const s = await ctl.create({ lines: [{ itemId, qty: 3 }], cashPiasters: 1000, cardPiasters: 2000 }, req());
    expect(s.totalPiasters).toBe(3000);
    const row = await db.sale.findFirst({ where: { number: s.number } });
    expect(row!.cashPiasters).toBe(1000);
    expect(row!.cardPiasters).toBe(2000);
    expect(row!.creditPiasters).toBe(0);
    expect(row!.changePiasters).toBe(0);
  });

  it('دفع أقل من الإجمالي: الباقي بيتسجل على العميل كدين', async () => {
    const s = await ctl.create({ lines: [{ itemId, qty: 2 }], cashPiasters: 500, partyId: customerId }, req());
    expect(s.totalPiasters).toBe(2000);
    const row = await db.sale.findFirst({ where: { number: s.number } });
    expect(row!.creditPiasters).toBe(1500);
    const owed = (await db.sale.findMany({ where: { partyId: customerId } })).reduce((a, x) => a + x.creditPiasters, 0);
    expect(owed).toBe(1500); // الدين بيتقرا من الفواتير الآجلة، مش من قيود منفصلة
  });

  it('دفع زيادة: الباقي للعميل بيتحسب كفكة', async () => {
    const s = await ctl.create({ lines: [{ itemId, qty: 1 }], cashPiasters: 5000 }, req());
    expect(s.changePiasters).toBe(4000);
    expect(s.totalPiasters).toBe(1000);
  });

  it('إلغاء فاتورة: المخزون بيرجع والفاتورة بتتقفل', async () => {
    const before = (await db.item.findUnique({ where: { id: itemId } }))!.stock;
    const s = await ctl.create({ lines: [{ itemId, qty: 2 }], cashPiasters: 2000 }, req());
    expect((await db.item.findUnique({ where: { id: itemId } }))!.stock).toBe(before - 2);
    await ctl.void(s.number, { reason: 'غلط في الصنف' }, req());
    expect((await db.item.findUnique({ where: { id: itemId } }))!.stock).toBe(before);
    const row = await db.sale.findFirst({ where: { number: s.number } });
    expect(row!.status).toBe('VOID');
  });

  it('قائمة الفواتير: بالتاريخ وبالرقم، والأحدث الأول', async () => {
    const today = new Date();
    const from = new Date(today.getFullYear(), today.getMonth(), today.getDate());
    const to = new Date(from.getTime() + 86400000);
    const rows = await ctl.list(undefined, undefined, undefined, undefined, undefined, undefined, undefined) as any;
    expect(rows.length).toBeGreaterThan(0);
    expect(rows[0].number).toBeGreaterThanOrEqual(rows[rows.length - 1].number);
    const dated = await ctl.list(`${from.getFullYear()}-${String(from.getMonth() + 1).padStart(2, '0')}-${String(from.getDate()).padStart(2, '0')}`,
      `${from.getFullYear()}-${String(from.getMonth() + 1).padStart(2, '0')}-${String(from.getDate()).padStart(2, '0')}`, undefined, undefined, undefined, undefined) as any;
    expect(dated.length).toBe(rows.length);
    const one = await ctl.list(undefined, undefined, '00000001', undefined, undefined, undefined) as any;
    expect(one.length).toBe(1);
    expect(one[0].number).toBe(1);
    expect(to.getTime()).toBeGreaterThan(from.getTime());
  });

  it('آخر فاتورة للكاشير وبالتفاصيل: السطور والمبلغ المدفوع', async () => {
    const s = await ctl.create({ lines: [{ itemId, qty: 1 }], cashPiasters: 1000 }, req());
    const last = await ctl.mine(req());
    expect(last?.number).toBe(s.number);
    const detail = await ctl.get(s.number);
    expect(detail.totalPiasters).toBe(1000);
    expect(detail.paidPiasters).toBe(1000);
    expect(detail.lines[0].itemId).toBe(itemId);
  });
});
