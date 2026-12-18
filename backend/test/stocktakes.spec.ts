import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { StocktakesController, tally } from '../src/stock/stocktakes.controller';
import { StockController } from '../src/stock/stock.controller';
import { SalesController } from '../src/sales/sales.controller';

/**
 * محضر الجرد: مسودة من غير أي تغيير في المخزون، وترحيل بيظبط بالفرق بس، ومرة واحدة،
 * ولو الرصيد اتحرك بين الجرد والترحيل بيوقف ويطلب تأكيد الكمية النهائية.
 */
describe('stocktakes: محضر الجرد', () => {
  let app: INestApplication, db: PrismaService, doc: StocktakesController, stock: StockController, sales: SalesController;
  let userId = 0, tea = 0, sugar = 0;
  const req = () => ({ user: { sub: userId, perms: ['stock_count', 'stock_receive', 'sell', 'cost', 'shifts_all'] } }) as any;
  const qty = async (id: number) => (await db.item.findUnique({ where: { id } }))!.stock;

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService); doc = app.get(StocktakesController); stock = app.get(StockController); sales = app.get(SalesController);
    await db.$executeRawUnsafe('TRUNCATE "StocktakeLine","Stocktake","StockMove","SaleLine","Sale","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    userId = (await db.user.findFirst({ where: { username: 'admin' } }))!.id;
    tea = (await db.item.create({ data: { activityId: 1, name: 'شاي', pricePiasters: 1000, costPiasters: 700, stock: 10 } })).id;
    sugar = (await db.item.create({ data: { activityId: 1, name: 'سكر', pricePiasters: 1200, costPiasters: 800, stock: 4 } })).id;
    await sales.open({ floatPiasters: 0 }, req());
  });
  afterAll(async () => { await app.close(); });

  it('مسودة: بتتجمع فيها الأصناف والفرق، والمخزون ما بيتغيرش خالص', async () => {
    const d = await doc.newDraft(userId, 'جرد أول الشهر');
    await doc.setLine(d.number, tea, 7);
    await doc.setLine(d.number, sugar, 6); // زيادة
    const one = await doc.detail(d.number);
    expect(one.status).toBe('DRAFT');
    expect(one.lines.length).toBe(2);
    // الفروق بالكمية: القطع لوحدها (٣ ناقص، ٢ زيادة) والكيلو لوحده
    expect(one.summary.minusPieces).toBe(3);
    expect(one.summary.plusPieces).toBe(2);
    expect(one.summary.minusLines).toBe(1);
    expect(one.summary.plusLines).toBe(1);
    expect(await qty(tea)).toBe(10); // مفيش تغيير قبل الترحيل
    expect(await qty(sugar)).toBe(4);
    const moves = await db.stockMove.count({ where: { itemId: tea } });
    expect(moves).toBe(0);
  });

  it('تعديل المعدود في المسودة بيغير الرقم المسجل بس', async () => {
    const list = await doc.summaries();
    const draft = list.find(x => x.status === 'DRAFT')!;
    await doc.setLine(draft.number, tea, 8);
    const one = await doc.detail(draft.number);
    expect(one.lines.find(l => l.itemId === tea)!.countedQty).toBe(8);
    expect(await qty(tea)).toBe(10);
  });

  it('ترحيل: الرصيد بيبقى المعدود، وحركة واحدة مربوطة برقم المحضر', async () => {
    const draft = (await doc.summaries()).find(x => x.status === 'DRAFT')!;
    await doc.postIt(draft.number, userId, false);
    expect(await qty(tea)).toBe(8);
    expect(await qty(sugar)).toBe(6);
    const moves = await db.stockMove.findMany({ where: { itemId: tea } });
    expect(moves.length).toBe(1);
    expect(moves[0].type).toBe('ADJUST');
    expect(moves[0].qty).toBe(-2);
    expect(moves[0].note).toContain(`محضر جرد رقم ${draft.number}`);
    const one = await doc.detail(draft.number);
    expect(one.status).toBe('POSTED');
    expect(one.postedAt).toBeTruthy();
    expect(one.postedBy).toBeTruthy();
  });

  it('ترحيل تاني لنفس المحضر بيترفض، ومفيش حركة زيادة', async () => {
    const posted = (await doc.summaries()).find(x => x.status === 'POSTED')!;
    await expect(doc.postIt(posted.number, userId, true)).rejects.toThrow(/اترحّل قبل كده/);
    expect((await db.stockMove.findMany({ where: { itemId: tea } })).length).toBe(1);
    expect(await qty(tea)).toBe(8);
  });

  it('حركة بين الجرد والترحيل: الترحيل بيوقف ويطلب تأكيد، وبعد التأكيد بيظبط على المعدود', async () => {
    const d = await doc.newDraft(userId, 'جرد بعد حركة');
    await doc.setLine(d.number, tea, 5); // الدفتري ٨ ساعتها
    await sales.create({ lines: [{ itemId: tea, qty: 2 }], cashPiasters: 2000 }, req()); // بقى ٦
    let err: any = null;
    try { await doc.postIt(d.number, userId, false); } catch (e) { err = e; }
    expect(err).toBeTruthy();
    expect(err.getStatus()).toBe(409);
    expect(`${err.getResponse().message}`).toContain('الرصيد اتغير');
    expect(await qty(tea)).toBe(6); // مفيش ترحيل حصل
    const out = await doc.postIt(d.number, userId, true);
    expect(out.moved.length).toBe(1);
    expect(out.moved[0].bookQty).toBe(8);
    expect(out.moved[0].currentQty).toBe(6);
    expect(await qty(tea)).toBe(5); // الكمية النهائية اللي المستخدم أكّدها
    const one = await doc.detail(d.number);
    const line = one.lines.find(l => l.itemId === tea)!;
    expect(line.currentQtyAtPost).toBe(6);
    expect(line.postedQty).toBe(-1); // ٥ − ٦: الفرق بس
  });

  it('محضر فاضي ما بيترحّلش، وقائمة المحاضر بترجع الحالة والملخص', async () => {
    const empty = await doc.newDraft(userId);
    await expect(doc.postIt(empty.number, userId, false)).rejects.toThrow(/فاضي/);
    const list = await doc.summaries();
    expect(list.length).toBeGreaterThanOrEqual(3);
    expect(list[0].number).toBeGreaterThan(list[list.length - 1].number);
    expect(list.some(x => x.status === 'POSTED' && x.plusPieces >= 0 && x.minusPieces >= 0)).toBe(true);
  });

  it('محضر مرحّل ما بيتعدلش', async () => {
    const posted = (await doc.summaries()).find(x => x.status === 'POSTED')!;
    await expect(doc.setLine(posted.number, tea, 99)).rejects.toThrow(/مرحّل/);
    await expect(doc.dropLine(posted.number, tea)).rejects.toThrow(/مرحّل/);
  });

  it('استلام بين الجرد والترحيل كمان بيتكتشف', async () => {
    const d = await doc.newDraft(userId);
    await doc.setLine(d.number, sugar, 3);
    await stock.receive({ itemId: sugar, qty: 4 }, req());
    await expect(doc.postIt(d.number, userId, false)).rejects.toThrow(/الرصيد اتغير/);
    await doc.postIt(d.number, userId, true);
    expect(await qty(sugar)).toBe(3);
  });
});

describe('tally: الفروق بالكمية مش بالصنف', () => {
  it('قطعة وكيلو ما بيتجمعوش في رقم واحد، وعدد الأصناف بيتحسب لوحده', () => {
    const t = tally([
      { countedQty: 21, bookQty: 24, unitType: 'PIECE' }, // -3
      { countedQty: 4, bookQty: 6, unitType: 'PIECE' },   // -2
      { countedQty: 17, bookQty: 18, unitType: 'PIECE' }, // -1
      { countedQty: 5000, bookQty: 5500, unitType: 'WEIGHT' }, // -500 جرام
      { countedQty: 11, bookQty: 8, unitType: 'PIECE' },  // +3
      { countedQty: 12, bookQty: 12, unitType: 'PIECE' }, // صفر
    ]);
    expect(t.minusPieces).toBe(6);      // 3 + 2 + 1 قطع
    expect(t.minusGrams).toBe(500);     // 0.5 كجم
    expect(t.plusPieces).toBe(3);
    expect(t.plusGrams).toBe(0);
    expect(t.minusLines).toBe(4);
    expect(t.plusLines).toBe(1);
  });
});
