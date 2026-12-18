import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { StockController } from '../src/stock/stock.controller';
import { SalesController } from '../src/sales/sales.controller';

describe('جرد: إعادة إنتاج العيب', () => {
  let app: INestApplication, db: PrismaService, stock: StockController, sales: SalesController, userId = 0, itemId = 0;
  const req = () => ({ user: { sub: userId, perms: ['stock_count', 'stock_receive', 'stock_writeoff', 'sell', 'cost', 'shifts_all'] } });
  const qty = async () => (await db.item.findUnique({ where: { id: itemId } }))!.stock;
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService); stock = app.get(StockController); sales = app.get(SalesController);
    await db.$executeRawUnsafe('TRUNCATE "StockMove","SaleLine","Sale","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    userId = (await db.user.findFirst({ where: { username: 'admin' } }))!.id;
    itemId = (await db.item.create({ data: { activityId: 1, name: 'شاي', pricePiasters: 1000, costPiasters: 700, stock: 10 } })).id;
    await sales.open({ floatPiasters: 0 }, req() as any);
  });
  afterAll(async () => { await app.close(); });

  it('جرد صنف ما بيلمسش صنف تاني، والجرد الجماعي بياخد رقم كل صنف', async () => {
    const other = (await db.item.create({ data: { activityId: 1, name: 'سكر', pricePiasters: 1000, costPiasters: 700, stock: 20 } })).id;
    await stock.count({ itemId, counted: 4, note: 'جرد' }, req() as any);
    expect(await qty()).toBe(4);
    expect((await db.item.findUnique({ where: { id: other } }))!.stock).toBe(20);
    await stock.countMany({ counts: [{ itemId, counted: 9 }, { itemId: other, counted: 3 }], note: 'جرد' }, req() as any);
    expect(await qty()).toBe(9);
    expect((await db.item.findUnique({ where: { id: other } }))!.stock).toBe(3);
    const moves = await db.stockMove.findMany({ where: { itemId }, orderBy: { id: 'desc' }, take: 2 });
    expect(moves.map(m => m.qty)).toEqual([5, -6]); // الفروق بس
  });

  it('جرد ٧ من ١٠ → ٧ وحركة -٣، وبعدها بيع ٢ → ٥، واستلام ٥ → ١٠', async () => {
    const out = await stock.count({ itemId, counted: 7, note: 'جرد' }, req() as any);
    console.log('count out:', JSON.stringify(out));
    expect(await qty()).toBe(7);
    const moves = await db.stockMove.findMany({ where: { itemId }, orderBy: { id: 'desc' } });
    console.log('moves:', JSON.stringify(moves.map(m => ({ type: m.type, qty: m.qty }))));
    await sales.create({ lines: [{ itemId, qty: 2 }], cashPiasters: 2000 }, req() as any);
    expect(await qty()).toBe(5);
    await stock.receive({ itemId, qty: 5 }, req() as any);
    expect(await qty()).toBe(10);
  });
});
