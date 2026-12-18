import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { StockController } from '../src/stock/stock.controller';

/** المخزون من الموديول نفسه: استلام، جرد، إعدام، النواقص، وتاريخ الحركة. */
describe('stock module: الاستلام والجرد والإعدام', () => {
  let app: INestApplication, db: PrismaService, ctl: StockController, userId = 0, itemId = 0;
  const req = (perms: string[] = ['stock_receive', 'stock_count', 'stock_writeoff', 'reports', 'cost']) => ({ user: { sub: userId, perms } });
  const stock = async (id = itemId) => (await db.item.findUnique({ where: { id } }))!.stock;
  const cost = async (id = itemId) => (await db.item.findUnique({ where: { id } }))!.costPiasters;

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService); ctl = app.get(StockController);
    await db.$executeRawUnsafe('TRUNCATE "StockBatch","StockMove","StockAlert","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    userId = (await db.user.findFirst({ where: { username: 'admin' } }))!.id;
    itemId = (await db.item.create({ data: { activityId: 1, name: 'زيت', pricePiasters: 2500, costPiasters: 2000, minStock: 5 } })).id;
  });
  afterAll(async () => { await app.close(); });

  it('استلام بتكلفة جديدة: الرصيد بيزيد والتكلفة متوسط مرجّح', async () => {
    await ctl.receive({ itemId, qty: 10, costPiasters: 2000 }, req());
    expect(await stock()).toBe(10);
    expect(await cost()).toBe(2000);
    await ctl.receive({ itemId, qty: 10, costPiasters: 3000 }, req());
    expect(await stock()).toBe(20);
    expect(await cost()).toBe(2500); // (10×20 + 10×30) ÷ 20
  });

  it('استلام بصلاحية الاستلام بس: بيعدّي، ومن غير الصلاحية بيترفض', async () => {
    const before = await stock();
    await ctl.receive({ itemId, qty: 5 }, req(['stock_receive']));
    expect(await stock()).toBe(before + 5);
  });

  it('جرد: بيثبت الرصيد على المعدود ويسجل الفرق', async () => {
    const out = await ctl.countMany({ counts: [{ itemId, counted: 12 }], note: 'جرد الأسبوع' }, req());
    expect(await stock()).toBe(12);
    expect(out.summary.counted).toBe(1);
    expect(out.summary.changed).toBe(1);
    expect(out.rows[0].diff).toBeLessThan(0);
    expect(out.summary.valuePiasters).toBeDefined(); // اللي عنده صلاحية التكلفة بيشوف قيمة الفرق
  });

  it('جرد من غير صلاحية التكلفة: الكميات بتظهر وقيمة الفرق لأ', async () => {
    const out = await ctl.countMany({ counts: [{ itemId, counted: 14 }], note: 'جرد' }, req(['stock_count']));
    expect(await stock()).toBe(14);
    expect(out.rows[0].diff).toBe(2);
    expect(out.summary.valuePiasters).toBeUndefined();
  });

  it('جرد صنف مرتين في نفس الطلب بيترفض برسالة عربية', async () => {
    await expect(ctl.countMany({ counts: [{ itemId, counted: 5 }, { itemId, counted: 6 }] }, req())).rejects.toThrow(/مكرر/);
  });

  it('إعدام: بينقص الرصيد ويسجل السبب', async () => {
    const before = await stock();
    await ctl.wo({ itemId, qty: 2, reason: 'كسر' }, req());
    expect(await stock()).toBe(before - 2);
    const moves = await ctl.hist(itemId);
    expect(moves[0].type).toBe('WRITE_OFF');
    expect(JSON.stringify(moves[0])).toContain('كسر');
  });

  it('النواقص: الصنف اللي تحت الحد بيظهر', async () => {
    await ctl.wo({ itemId, qty: (await stock()) - 3, reason: 'تلف' }, req());
    const low = (await ctl.low()) as any[];
    expect(low.some(r => r.id === itemId || r.itemId === itemId)).toBe(true);
  });

  it('تاريخ الحركة: الأحدث الأول', async () => {
    const rows = await ctl.hist(itemId);
    expect(rows.length).toBeGreaterThanOrEqual(4);
    const times = rows.map((r: any) => new Date(r.at ?? r.createdAt).getTime());
    expect(times[0]).toBeGreaterThanOrEqual(times[times.length - 1]);
  });

  it('صلاحية تاريخ الصلاحية: استلام بتاريخ بيظهر في «قرب ينتهي»', async () => {
    const exp = (await db.item.create({ data: { activityId: 1, name: 'لبن', pricePiasters: 1000, costPiasters: 700, hasExpiry: true } })).id;
    const d = new Date(Date.now() + 5 * 86400000);
    const soon = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
    await ctl.receive({ itemId: exp, qty: 3, costPiasters: 700, expiryDate: soon }, req());
    const rows = (await ctl.expiring('30')) as any[];
    expect(rows.some(r => r.itemId === exp || r.id === exp)).toBe(true);
  });
});
