import { Body, Controller, Delete, Get, Param, ParseIntPipe, Post, Put, Query, Req } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { Need, NeedAny } from '../auth/guard';
import { fail } from '../common/errors';

const withV = (i: any) => { const { image, ...rest } = i; return { ...rest, imageV: image ? image.updatedAt.getTime() : null }; };
const IMG = { select: { updatedAt: true } };
const UNITS = { select: { id: true, name: true, factor: true, pricePiasters: true, barcode: true }, orderBy: { factor: 'asc' as const } };

@Controller('items')
export class ItemsController {
  constructor(private db: PrismaService) {}

  @Get() list(@Query('q') q?: string, @Query('categoryId') categoryId?: string, @Query('shelf') shelf?: string, @Query('limit') limit?: string) {
    const take = Math.min(Math.max(parseInt(limit ?? '', 10) || 50, 1), 1000);
    return this.db.item.findMany({ include: { category: true, image: IMG, units: UNITS }, where: { active: true, ...(categoryId ? { categoryId: Number(categoryId) } : {}), ...(shelf ? { shelf } : {}), ...(q ? { OR: [
      { name: { contains: q, mode: 'insensitive' } }, { barcode: q }] } : {}) }, orderBy: { name: 'asc' }, take }).then(r => r.map(withV));
  }
  /** Distinct shelf names, for the stocktake filter. */
  @Get('shelves') shelves() {
    return this.db.item.findMany({ where: { active: true, shelf: { not: null } }, select: { shelf: true }, distinct: ['shelf'], orderBy: { shelf: 'asc' } }).then(r => r.map(x => x.shelf));
  }
  @Get(':id/image') async image(@Param('id', ParseIntPipe) id: number) {
    const r = await this.db.itemImage.findUnique({ where: { itemId: id } });
    return { data: r?.data ?? null, v: r ? r.updatedAt.getTime() : null };
  }
  @Need('items_edit') @Put(':id/image') async setImage(@Param('id', ParseIntPipe) id: number, @Body() b: { data?: string }) {
    const data = String(b?.data ?? '');
    if (!/^[A-Za-z0-9+/=]+$/.test(data) || data.length > 120_000) fail('الصورة غير صالحة أو كبيرة.', 'اختار صورة PNG أو JPG أصغر.');
    const head = Buffer.from(data.slice(0, 16), 'base64');
    const png = head.subarray(0, 4).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47])), jpg = head[0] === 0xff && head[1] === 0xd8;
    if (!png && !jpg) fail('الملف ده مش صورة PNG أو JPG.', 'اختار صورة بصيغة PNG أو JPG.');
    if (!(await this.db.item.findUnique({ where: { id } }))) fail('الصنف مش موجود.', 'اختار صنف من القائمة.', 404);
    const r = await this.db.itemImage.upsert({ where: { itemId: id }, create: { itemId: id, data }, update: { data } });
    return { ok: true, v: r.updatedAt.getTime() };
  }
  @Need('items_edit') @Delete(':id/image') async clearImage(@Param('id', ParseIntPipe) id: number) {
    await this.db.itemImage.deleteMany({ where: { itemId: id } });
    return { ok: true };
  }
  /** Replace the extra selling units of a piece item. Each: name (free text), factor (base units inside it), price, optional barcode. */
  @Need('items_edit') @Put(':id/units') async setUnits(@Param('id', ParseIntPipe) id: number, @Body() b: { units?: { name: string; factor: number; pricePiasters: number; barcode?: string }[] }) {
    const it = await this.db.item.findUnique({ where: { id } });
    if (!it) fail('الصنف مش موجود.', 'حدّث القايمة.', 404);
    if (it!.unitType === 'WEIGHT') fail('الصنف ده بيتباع بالوزن، ومينفعش له وحدات تانية.', 'الوحدات للأصناف اللي بتتباع بالقطعة بس.');
    const list = b.units ?? [];
    if (!Array.isArray(list) || list.length > 10) fail('عدد الوحدات كبير.', 'اكتب 10 وحدات على الأكتر.');
    const names = new Set<string>(), codes = new Set<string>();
    const clean = list.map(u => {
      const name = String(u.name ?? '').trim();
      if (!name || name.length > 20) fail('اسم الوحدة غير صحيح.', 'اكتب اسم الوحدة (مثلاً كرتونة) بحد أقصى 20 حرف.');
      if (names.has(name) || name === it!.unit) fail(`الوحدة «${name}» مكررة.`, 'كل وحدة لها اسم مختلف.');
      names.add(name);
      if (!Number.isInteger(u.factor) || u.factor < 2 || u.factor > 100000) fail(`عدد القطع في «${name}» غير صحيح.`, 'اكتب عدد صحيح من 2 فوق (مثلاً 12).');
      if (!Number.isInteger(u.pricePiasters) || u.pricePiasters <= 0) fail(`سعر «${name}» غير صحيح.`, 'اكتب السعر بالأرقام (أكبر من صفر).');
      const barcode = (u.barcode ?? '').trim() || null;
      if (barcode) { if (codes.has(barcode)) fail('باركود مكرر بين الوحدات.', 'كل وحدة لها باركود مختلف.'); codes.add(barcode); }
      return { name, factor: u.factor, pricePiasters: u.pricePiasters, barcode };
    });
    for (const u of clean) if (u.barcode) {
      const other = await this.db.item.findUnique({ where: { barcode: u.barcode } }), ou = await this.db.itemUnit.findUnique({ where: { barcode: u.barcode } });
      if (other || (ou && ou.itemId !== id)) fail(`باركود «${u.name}» مستخدم لصنف تاني.`, 'غيّر الباركود.');
    }
    await this.db.$transaction([this.db.itemUnit.deleteMany({ where: { itemId: id } }), this.db.itemUnit.createMany({ data: clean.map(u => ({ ...u, itemId: id })) })]);
    return this.db.itemUnit.findMany({ where: { itemId: id }, ...UNITS });
  }
  @Get('barcode/:code') async byBarcode(@Param('code') code: string) {
    let i = await this.db.item.findUnique({ where: { barcode: code }, include: { image: IMG, units: UNITS } });
    if (!i) {
      // a carton/roll barcode: the same item, already set to sell in that unit
      const u = await this.db.itemUnit.findUnique({ where: { barcode: code }, include: { item: { include: { image: IMG, units: UNITS } } } });
      if (u && u.item.active) return { ...withV(u.item), sellUnit: { id: u.id, name: u.name, factor: u.factor, pricePiasters: u.pricePiasters } };
    }
    if (!i || !i.active) fail('الباركود ده مش مسجل.', 'اكتب الصنف الأول من شاشة الأصناف أو اضغط «إضافة سريعة».', 404);
    return withV(i);
  }
  @Need('items_edit') @Post() async create(@Body() b: any) {
    this.check(b);
    if (b.barcode && ((await this.db.item.findUnique({ where: { barcode: b.barcode } })) || (await this.db.itemUnit.findUnique({ where: { barcode: b.barcode } }))))
      fail('الباركود مستخدم لصنف تاني.', 'غيّر الباركود أو افتح الصنف الموجود وعدّله.');
    return this.db.item.create({ data: { name: b.name, barcode: b.barcode || null, unit: b.unitType === 'WEIGHT' ? 'كجم' : (b.unit ?? 'قطعة'), unitType: b.unitType === 'WEIGHT' ? 'WEIGHT' : 'PIECE', categoryId: b.categoryId ?? null,
      costPiasters: b.costPiasters ?? 0, pricePiasters: b.pricePiasters, minStock: b.minStock ?? 0, shelf: this.shelf(b.shelf) } });
  }
  @Need('items_edit') @Put(':id') async update(@Param('id', ParseIntPipe) id: number, @Body() b: any, @Req() r: any) {
    this.check(b);
    if (b.active === false && !(r.user.perms ?? []).includes('items_delete')) fail('حذف الصنف لصاحب المحل فقط.', 'اطلب من صاحب المحل يوقف الصنف.', 403);
    return this.db.item.update({ where: { id }, data: { name: b.name, barcode: b.barcode || null, unit: b.unitType === 'WEIGHT' ? 'كجم' : b.unit, unitType: b.unitType, categoryId: b.categoryId,
      costPiasters: b.costPiasters, pricePiasters: b.pricePiasters, minStock: b.minStock, active: b.active, shelf: this.shelf(b.shelf) } });
  }
  private shelf(v: any) {
    const s = String(v ?? '').trim();
    if (s.length > 50) fail('اسم الرف طويل.', 'اكتب اسم أقصر من 50 حرف.');
    return s || null;
  }
  /** Hard delete only for an item that was never used; an item with history is deactivated instead. */
  @Need('items_delete') @Delete(':id') async remove(@Param('id', ParseIntPipe) id: number) {
    const it = await this.db.item.findUnique({ where: { id } });
    if (!it) fail('الصنف مش موجود.', 'حدّث القايمة.', 404);
    const used = (await this.db.stockMove.count({ where: { itemId: id } })) + (await this.db.saleLine.count({ where: { itemId: id } }));
    if (used > 0) fail('الصنف ده ليه حركة (بيع أو مخزون)، ومينفعش يتمسح نهائي.', 'وقّفه من شاشة الأصناف بدل المسح: هيختفي من البيع ويبقى في التقارير القديمة.');
    await this.db.item.delete({ where: { id } });
    return { ok: true };
  }
  /** Item card: every movement in the period with a running balance, plus sales/purchase totals. */
  // The card is opened from the items screen (items_edit) as well as from stock
  // (stock_manage): whoever can see the item can open its card.
  @NeedAny('stock_manage', 'items_edit') @Get(':id/card') async card(@Param('id', ParseIntPipe) id: number, @Query('from') from?: string, @Query('to') to?: string, @Req() r?: any) {
    const it = await this.db.item.findUnique({ where: { id }, include: { category: { select: { name: true } } } });
    if (!it) fail('الصنف مش موجود.', 'حدّث القايمة.', 404);
    const ok = (v?: string) => !v || /^\d{4}-\d{2}-\d{2}$/.test(v);
    if (!ok(from) || !ok(to)) fail('التاريخ غير صحيح.', 'اختار التاريخ من التقويم (سنة-شهر-يوم).');
    const start = from ? new Date(`${from}T00:00:00`) : new Date(Date.now() - 30 * 86400000);
    const end = to ? new Date(new Date(`${to}T00:00:00`).getTime() + 86400000) : new Date(Date.now() + 86400000);
    const moves = await this.db.stockMove.findMany({ where: { itemId: id, at: { gte: start, lt: end } }, orderBy: [{ at: 'desc' }, { id: 'desc' }], take: 500 });
    // running balance: walk back from the current stock
    let bal = it.stock;
    const rows = moves.map(m => { const r = { at: m.at, type: m.type, qty: m.qty, note: m.note, balance: bal }; bal -= m.qty; return r; });
    const sales = await this.db.saleLine.findMany({ where: { itemId: id, sale: { at: { gte: start, lt: end }, status: { not: 'VOID' } } }, orderBy: [{ sale: { number: 'desc' } }],
      include: { sale: { select: { number: true, at: true, discountPiasters: true, subtotalPiasters: true, user: { select: { fullName: true } } } } } });
    const w = it.unitType === 'WEIGHT';
    const soldQty = sales.reduce((a, l) => a + l.qty * l.unitFactor, 0);
    const salesPiasters = sales.reduce((a, l) => a + (w ? Math.round((l.unitPricePiasters * l.qty) / 1000) : l.unitPricePiasters * l.qty) - l.lineDiscountPiasters, 0);
    const costPiasters = sales.reduce((a, l) => a + (w ? Math.round((l.unitCostPiasters * l.qty) / 1000) : l.unitCostPiasters * l.qty), 0);
    const purchased = await this.db.purchaseLine.findMany({ where: { itemId: id, purchase: { at: { gte: start, lt: end }, status: { not: 'VOID' } } } });
    // the shelf's average cost is sent only to someone who may see cost; the screen hides it,
    // but a user without the permission must not receive it in the answer at all
    const seesCost = Array.isArray(r?.user?.perms) && r.user.perms.includes('cost');
    return { item: { id: it.id, name: it.name, barcode: it.barcode, shelf: it.shelf, unit: it.unit, unitType: it.unitType, stock: it.stock,
        ...(seesCost ? { costPiasters: it.costPiasters } : {}), category: it.category?.name ?? null },
      from: start.toISOString().slice(0, 10), to: new Date(end.getTime() - 86400000).toISOString().slice(0, 10), moves: rows,
      // every sale of this item in the period, with who sold it (empty when the row has no seller, e.g. very old data)
      salesLines: sales.map(l => ({ saleNumber: l.sale.number, at: l.sale.at, qty: l.qty * l.unitFactor,
        amountPiasters: (w ? Math.round((l.unitPricePiasters * l.qty) / 1000) : l.unitPricePiasters * l.qty) - l.lineDiscountPiasters,
        seller: l.sale.user?.fullName ?? '' })),
      totals: { soldQty, salesPiasters, costPiasters, profitPiasters: salesPiasters - costPiasters, purchasedQty: purchased.reduce((a, l) => a + l.qty, 0), purchasedPiasters: purchased.reduce((a, l) => a + l.amountPiasters, 0) } };
  }
  private check(b: any) {
    if (!b.name?.trim()) fail('اسم الصنف فاضي.', 'اكتب اسم الصنف.');
    if (!Number.isInteger(b.pricePiasters) || b.pricePiasters < 0) fail('سعر البيع غير صحيح.', 'اكتب سعر بيع صفر أو أكبر.');
  }
}
