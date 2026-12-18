import { Body, Controller, Delete, Get, Param, ParseIntPipe, Post, Req } from '@nestjs/common';
import { Need } from '../auth/guard';
import { PrismaService } from '../prisma.service';
import { activityId as act } from '../common/activity-context';
import { fail } from '../common/errors';
import { StockService } from './stock.service';

/**
 * محضر الجرد: مستند بمسودة. مفيش أي تغيير في المخزون قبل «ترحيل الجرد»،
 * والترحيل بيظبط الرصيد بالفرق بس، ومرة واحدة.
 */

/** الفروق بالكمية: القطع لوحدها والكيلو بالجرام لوحده، وعدد الأصناف اللي فيها زيادة/ناقص. */
export function tally(lines: { diff?: number; countedQty: number; bookQty: number; unitType?: string }[]) {
  let plusPieces = 0, minusPieces = 0, plusGrams = 0, minusGrams = 0, plusLines = 0, minusLines = 0;
  for (const l of lines) {
    const diff = l.diff ?? (l.countedQty - l.bookQty);
    if (diff === 0) continue;
    const weight = l.unitType === 'WEIGHT';
    if (diff > 0) { plusLines++; if (weight) plusGrams += diff; else plusPieces += diff; }
    else { minusLines++; if (weight) minusGrams += -diff; else minusPieces += -diff; }
  }
  return { plusLines, minusLines, plusPieces, minusPieces, plusGrams, minusGrams };
}

@Controller('stocktakes')
export class StocktakesController {
  constructor(private db: PrismaService, private stock: StockService) {}

  @Need('stock_count') @Get() list() { return this.summaries(); }

  @Need('stock_count') @Post() create(@Body() b: any, @Req() r: any) { return this.newDraft(r.user.sub, b?.note); }

  @Need('stock_count') @Get(':number') one(@Param('number', ParseIntPipe) n: number) { return this.detail(n); }

  /** إضافة صنف أو تعديل المعدود في مسودة. الرصيد الدفتري بيتسجل أول مرة بس. */
  @Need('stock_count') @Post(':number/lines') addLine(@Param('number', ParseIntPipe) n: number, @Body() b: any) {
    return this.setLine(n, Number(b?.itemId), b?.countedQty);
  }

  @Need('stock_count') @Delete(':number/lines/:itemId') removeLine(@Param('number', ParseIntPipe) n: number, @Param('itemId', ParseIntPipe) itemId: number) {
    return this.dropLine(n, itemId);
  }

  /** الترحيل: بيرفض لو الرصيد اتغير من وقت الجرد لحد الآن، إلا لو المستخدم أكّد الكمية النهائية. */
  @Need('stock_count') @Post(':number/post') post(@Param('number', ParseIntPipe) n: number, @Body() b: any, @Req() r: any) {
    return this.postIt(n, r.user.sub, b?.confirm === true);
  }

  private async nextNumber(tx: any) {
    const counter = `stocktake:${act()}`;
    await tx.$executeRaw`INSERT INTO "Counter" (name, value) VALUES (${counter}, 0) ON CONFLICT (name) DO NOTHING`;
    const c = await tx.$queryRaw<{ value: number }[]>`UPDATE "Counter" SET value = value + 1 WHERE name = ${counter} RETURNING value`;
    return c[0].value;
  }

  async newDraft(userId: number, note?: string) {
    return this.db.$transaction(async tx => {
      const number = await this.nextNumber(tx);
      const d = await tx.stocktake.create({ data: { activityId: act(), number, createdBy: userId, note: (note ?? '').trim() || null } });
      return { id: d.id, number: d.number, status: d.status };
    });
  }

  async summaries() {
    const rows = await this.db.stocktake.findMany({ where: { activityId: act() }, orderBy: { number: 'desc' }, take: 200,
      include: { lines: { select: { bookQty: true, countedQty: true } } } });
    const users = new Map((await this.db.user.findMany({ select: { id: true, fullName: true, username: true } })).map(u => [u.id, u.fullName || u.username]));
    return rows.map(d => {
      const t = tally(d.lines as any[]);
      return { id: d.id, number: d.number, status: d.status, note: d.note, at: d.createdAt, postedAt: d.postedAt,
        by: users.get(d.createdBy) ?? '', postedBy: d.postedBy ? (users.get(d.postedBy) ?? '') : null,
        lines: d.lines.length, ...t };
    });
  }

  async detail(number: number) {
    const d = await this.db.stocktake.findFirst({ where: { activityId: act(), number },
      include: { lines: { include: { item: { select: { id: true, name: true, unitType: true, unit: true, costPiasters: true, stock: true } } } } } });
    if (!d) fail('محضر الجرد مش موجود.', 'اختار محضر من القائمة.', 404);
    const users = new Map((await this.db.user.findMany({ select: { id: true, fullName: true, username: true } })).map(u => [u.id, u.fullName || u.username]));
    const lines = d.lines.map(l => {
      const diff = l.countedQty - l.bookQty;
      const per = l.item.unitType === 'WEIGHT' ? 1000 : 1;
      return { itemId: l.itemId, name: l.item.name, unitType: l.item.unitType, unit: l.item.unit,
        bookQty: l.bookQty, countedQty: l.countedQty, diff, currentQty: l.item.stock,
        valuePiasters: Math.round((diff * l.item.costPiasters) / per),
        postedQty: l.postedQty, currentQtyAtPost: l.currentQtyAtPost };
    }).sort((a, b) => a.name.localeCompare(b.name, 'ar'));
    const value = lines.reduce((a, l) => a + l.valuePiasters, 0);
    return { id: d.id, number: d.number, status: d.status, note: d.note, at: d.createdAt, postedAt: d.postedAt,
      by: users.get(d.createdBy) ?? '', postedBy: d.postedBy ? (users.get(d.postedBy) ?? '') : null,
      lines, summary: { lines: lines.length, ...tally(lines), valuePiasters: value } };
  }

  async setLine(number: number, itemId: number, countedQty: unknown) {
    if (!Number.isInteger(itemId)) fail('الصنف غير صحيح.', 'اختار صنف من القائمة.');
    if (!Number.isInteger(countedQty) || (countedQty as number) < 0) fail('الكمية المعدودة غير صحيحة.', 'اكتب رقم صفر أو أكبر.');
    return this.db.$transaction(async tx => {
      const d = await tx.$queryRaw<{ id: number; status: string }[]>`SELECT id, status FROM "Stocktake" WHERE "activityId" = ${act()} AND number = ${number} FOR UPDATE`;
      if (!d.length) fail('محضر الجرد مش موجود.', 'اختار محضر من القائمة.', 404);
      if (d[0].status !== 'DRAFT') fail('المحضر ده مرحّل ومش بيتعدل.', 'افتح محضر جديد لو عايز تعدّل الجرد.');
      const it = await tx.$queryRaw<{ stock: number }[]>`SELECT stock FROM "Item" WHERE id = ${itemId} AND "activityId" = ${act()}`;
      if (!it.length) fail('الصنف مش موجود.', 'حدّث القايمة وجرّب تاني.', 404);
      const book = it[0].stock;
      await tx.$executeRaw`INSERT INTO "StocktakeLine" ("activityId","stocktakeId","itemId","bookQty","countedQty")
        VALUES (${act()}, ${d[0].id}, ${itemId}, ${book}, ${countedQty as number})
        ON CONFLICT ("activityId","stocktakeId","itemId") DO UPDATE SET "countedQty" = ${countedQty as number}`;
      return { ok: true };
    });
  }

  async dropLine(number: number, itemId: number) {
    return this.db.$transaction(async tx => {
      const d = await tx.stocktake.findFirst({ where: { activityId: act(), number } });
      if (!d) fail('محضر الجرد مش موجود.', 'اختار محضر من القائمة.', 404);
      if (d.status !== 'DRAFT') fail('المحضر ده مرحّل ومش بيتعدل.', 'افتح محضر جديد لو عايز تعدّل الجرد.');
      await tx.stocktakeLine.deleteMany({ where: { activityId: act(), stocktakeId: d.id, itemId } });
      return { ok: true };
    });
  }

  /** الترحيل: قفل على المحضر، فحص إن الرصيد ما اتغيرش، وبعدين حركة تسوية لكل سطر بالفرق. */
  async postIt(number: number, userId: number, confirm: boolean) {
    return this.db.$transaction(async tx => {
      const d = await tx.$queryRaw<{ id: number; status: string }[]>`SELECT id, status FROM "Stocktake" WHERE "activityId" = ${act()} AND number = ${number} FOR UPDATE`;
      if (!d.length) fail('محضر الجرد مش موجود.', 'اختار محضر من القائمة.', 404);
      if (d[0].status === 'POSTED') fail('المحضر ده اترحّل قبل كده.', 'افتح قائمة المحاضر وشوف المحضر المرحّل، أو اعمل محضر جديد.');
      const lines = await tx.$queryRaw<{ itemId: number; bookQty: number; countedQty: number; name: string; stock: number; costPiasters: number; unitType: string }[]>`
        SELECT l."itemId", l."bookQty", l."countedQty", i.name, i.stock, i."costPiasters", i."unitType"
        FROM "StocktakeLine" l JOIN "Item" i ON i.id = l."itemId" AND i."activityId" = l."activityId"
        WHERE l."activityId" = ${act()} AND l."stocktakeId" = ${d[0].id} FOR UPDATE OF i`;
      if (!lines.length) fail('المحضر فاضي.', 'ضيف الأصناف اللي عدّيتها الأول، وبعدها رحّل.');
      // الرصيد اتغير من وقت الجرد؟ بنوقف ونطلب تأكيد بالكمية النهائية
      const moved = lines.filter(l => l.stock !== l.bookQty)
        .map(l => ({ itemId: l.itemId, name: l.name, bookQty: l.bookQty, currentQty: l.stock, countedQty: l.countedQty }));
      if (moved.length && !confirm) {
        fail(`الرصيد اتغير في ${moved.length} صنف من وقت الجرد. راجع الكمية النهائية قبل الترحيل.`,
          'شوف الرصيد وقت الجرد والرصيد الحالي، وأكّد الكمية اللي هتترحّل.', 409);
      }
      for (const l of lines) {
        const diff = l.countedQty - l.stock; // بالفرق بس، عشان ما يدوسش على حركة حصلت بعد الجرد
        if (diff !== 0) await this.stock.move(tx, l.itemId, 'ADJUST', diff, userId, `محضر جرد رقم ${number}`);
        const per = l.unitType === 'WEIGHT' ? 1000 : 1;
        await tx.stocktakeLine.updateMany({ where: { activityId: act(), stocktakeId: d[0].id, itemId: l.itemId },
          data: { postedQty: diff, postedValuePiasters: Math.round((diff * l.costPiasters) / per), currentQtyAtPost: l.stock } });
      }
      await tx.stocktake.updateMany({ where: { activityId: act(), id: d[0].id }, data: { status: 'POSTED', postedBy: userId, postedAt: new Date() } });
      return { number, posted: lines.length, moved };
    });
  }
}
