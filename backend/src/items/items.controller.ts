import { Body, Controller, Delete, Get, Param, ParseIntPipe, Post, Put, Query, Req } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { activityId as act } from '../common/activity-context';
import { Need, NeedAny } from '../auth/guard';
import { gramsForPrice, parseScale, scaleCfg } from '../common/scale';
import { fail } from '../common/errors';
import { StockService } from '../stock/stock.service';
import { HEADERS_AR, ImportRow, parseCsv, readImportRows, toCsv } from './items-import';
import { audit } from '../common/audit';
import { digitsLatin, idsByNameKey, searchKey } from '../common/search';
import { KayanService } from '../kayan/kayan.service';
import { LABEL_CODE_LENS, labelCode } from './label-code';
import { PRICE_DEFAULTS, costPrefixes, instalmentPrice, pctOf, priceFromCost } from '../common/pricing';
import { marginSettings } from '../common/reprice';

// `noReceiptOrValue`: the item was never received (or its cost was never typed), so a sale of it carries no real cost.
// A cashier must never receive cost, so the till gets this one flag instead of the number behind it.
const withV = (i: any) => { const { image, ...rest } = i; return { ...rest, imageV: image ? image.updatedAt.getTime() : null, noReceiptOrValue: (i.costPiasters ?? 0) === 0 }; };
const IMG = { select: { updatedAt: true } };
const UNITS = { select: { id: true, name: true, factor: true, pricePiasters: true, barcode: true }, orderBy: { factor: 'asc' as const } };

@Controller('items')
export class ItemsController {
  constructor(private db: PrismaService, private stock: StockService, private kayan: KayanService) {}

  /// Paired, the office owns the catalogue: every door into an item edit says
  /// so with the owner's words (scenarios 1.2, 1.3, 1.4) instead of writing a
  /// change the next read would silently undo.
  private async locked(what: 'priceEdit' | 'addItem' | 'removeItem') { await this.kayan.refusePaired(what); }

  @Get() async list(@Query('q') q?: string, @Query('categoryId') categoryId?: string, @Query('shelf') shelf?: string, @Query('limit') limit?: string, @Query('offset') offset?: string) {
    const take = Math.min(Math.max(parseInt(limit ?? '', 10) || 500, 1), 5000);
    const skip = Math.max(parseInt(offset ?? '', 10) || 0, 0);
    // the name is matched after folding أ/إ/آ/ا, ى/ي, ة/ه, tashkeel and Arabic-Indic digits; a barcode is matched exactly (digits only folded)
    const nameIds = q && searchKey(q) ? await idsByNameKey(this.db, 'Item', q) : [];
    const where: any = { active: true, ...(categoryId ? { categoryId: Number(categoryId) } : {}), ...(shelf ? { shelf } : {}), ...(q ? { OR: [
      { id: { in: nameIds } }, { barcode: q }, ...(digitsLatin(q) !== q ? [{ barcode: digitsLatin(q) }] : [])] } : {}) };
    const rows = await this.db.item.findMany({ include: { category: true, image: IMG, units: UNITS, priceTiers: { orderBy: { minQty: 'asc' } } }, where, orderBy: { name: 'asc' }, take, skip });
    return rows.map(withV); // a full page means there may be more: the screen asks for the next offset
  }

  /** Everything the item list knows, as the same CSV the import reads. Cost only for a user who may see it. */
  @Need('items_edit') @Get('export') async export(@Req() r: any) {
    const withCost = (r.user.perms ?? []).includes('cost');
    const items = await this.db.item.findMany({ where: { active: true }, include: { category: true }, orderBy: { name: 'asc' } });
    const rows: (string | number | null)[][] = [withCost ? HEADERS_AR : HEADERS_AR.filter(h => h !== 'التكلفة')];
    for (const i of items) {
      const row: (string | number | null)[] = [i.name, i.barcode ?? '', i.category?.name ?? '', (i.pricePiasters / 100).toFixed(2)];
      if (withCost) row.push((i.costPiasters / 100).toFixed(2));
      row.push(i.stock, i.minStock, i.unitType === 'WEIGHT' ? 'كيلو' : 'قطعة', i.shelf ?? '');
      rows.push(row);
    }
    return { csv: toCsv(rows), count: items.length };
  }

  /** Dry run: every row comes back as جديد / تحديث / خطأ with the Arabic reason. Nothing is saved. */
  @Need('items_edit') @Post('import/preview') async preview(@Body() b: { csv?: string }, @Req() r: any) {
    const rows = readImportRows(parseCsv(`${b?.csv ?? ''}`));
    const withCost = (r.user.perms ?? []).includes('cost');
    const out = [];
    for (const row of rows) {
      const existing = row.error ? null : await this.db.item.findFirst({ where: { ...(row.barcode ? { barcode: row.barcode } : { active: true, name: row.name }) } });
      if (!row.error && row.barcode) {
        const unit = existing ? null : await this.db.itemUnit.findUnique({ where: { activityId_barcode: { activityId: act(), barcode: row.barcode } } });
        if (unit || (existing && !existing.active)) row.error = `السطر ${row.row}: الباركود مستخدم لصنف تاني.`;
      }
      out.push({ ...row, ...(withCost ? {} : { costPiasters: undefined }), itemId: existing?.id ?? null,
        status: row.error ? 'ERROR' : existing ? 'UPDATE' : 'NEW', currentStock: existing?.stock ?? null, currentPrice: existing?.pricePiasters ?? null });
    }
    return { rows: out, summary: { total: out.length, new: out.filter(x => x.status === 'NEW').length,
      update: out.filter(x => x.status === 'UPDATE').length, error: out.filter(x => x.status === 'ERROR').length }, withCost };
  }

  /** The import itself: one transaction, opening stock as a stock movement named «رصيد أول المدة». */
  @Need('items_edit') @Post('import/commit') async commit(@Body() b: { csv?: string }, @Req() r: any) {
    await this.locked('addItem');
    const rows = readImportRows(parseCsv(`${b?.csv ?? ''}`));
    const usable = rows.filter(x => !x.error);
    if (!usable.length) fail('مفيش سطر صالح في الملف.', 'صحّح الأسطر اللي فيها خطأ من جدول المعاينة وجرّب تاني.');
    const withCost = (r.user.perms ?? []).includes('cost');
    const userId = r.user.sub;
    return this.db.$transaction(async tx => {
      let created = 0, updated = 0;
      const errors: string[] = [];
      for (const row of usable as ImportRow[]) {
        const existing = await tx.item.findFirst({ where: { ...(row.barcode ? { barcode: row.barcode } : { active: true, name: row.name }) } });
        if (row.barcode) {
          const unit = existing ? null : await tx.itemUnit.findUnique({ where: { activityId_barcode: { activityId: act(), barcode: row.barcode } } });
          if (unit || (existing && !existing.active)) fail('الباركود مستخدم لصنف تاني.', 'غيّر الباركود أو افتح الصنف الموجود وعدّله.');
        }
        let categoryId: number | null = existing?.categoryId ?? null;
        if (row.category) {
          const c = await tx.category.upsert({ where: { activityId_name: { activityId: act(), name: row.category } }, update: {}, create: { name: row.category, activityId: act() } });
          categoryId = c.id;
        }
        const cost = withCost && row.costPiasters !== null ? row.costPiasters : existing?.costPiasters ?? 0;
        if (existing) {
          await tx.item.update({ where: { id: existing.id }, data: {
            name: row.name, barcode: row.barcode ?? existing.barcode, categoryId,
            ...(withCost ? { costPiasters: cost } : {}), pricePiasters: row.pricePiasters!, minStock: row.minStock, shelf: row.shelf,
          } });
          if (row.stock !== null && row.stock !== existing.stock)
            await this.stock.move(tx, existing.id, 'ADJUST', row.stock - existing.stock, userId, 'تعديل من استيراد');
          updated++;
        } else {
          const it = await tx.item.create({ data: { activityId: act(), 
            name: row.name, barcode: row.barcode, categoryId, unitType: row.unitType, unit: row.unitType === 'WEIGHT' ? 'كجم' : 'قطعة',
            costPiasters: cost, pricePiasters: row.pricePiasters!, minStock: row.minStock, shelf: row.shelf,
          } });
          if (row.stock && row.stock > 0) await this.stock.move(tx, it.id, 'RECEIVE', row.stock, userId, 'رصيد أول المدة');
          created++;
        }
      }
      for (const bad of rows.filter(x => x.error)) errors.push(bad.error!);
      return { created, updated, errors, skipped: errors.length };
    });
  }
  /**
   * The items this shop rings up most, for the till's quick pad.
   * Ranked by how many sale lines each one had over the last 30 days - a count,
   * not money, so a kilo item and a piece item are compared the same way.
   * With no sales yet the pad still fills, from the catalogue in name order.
   */
  @Get('quick') async quick(@Query('limit') limit?: string) {
    const take = Math.min(Math.max(parseInt(limit ?? '', 10) || 12, 1), 24);
    const since = new Date(Date.now() - 30 * 86400000);
    const lines = await this.db.saleLine.findMany({
      where: { sale: { at: { gte: since }, status: { not: 'VOID' } } },
      select: { itemId: true },
    });
    const count = new Map<number, number>();
    for (const l of lines) count.set(l.itemId, (count.get(l.itemId) ?? 0) + 1);
    const ids = [...count.entries()].sort((a, b) => b[1] - a[1]).map(([id]) => id).slice(0, take);
    const picked: any[] = [];
    if (ids.length) {
      const rows = await this.db.item.findMany({ where: { id: { in: ids }, active: true }, include: { category: true, image: IMG, units: UNITS } });
      const byId = new Map(rows.map((r) => [r.id, r]));
      for (const id of ids) { const r = byId.get(id); if (r) picked.push(withV(r)); }
    }
    if (picked.length < take) {
      const more = await this.db.item.findMany({
        where: { active: true, id: { notIn: [...ids, 0] } },
        include: { category: true, image: IMG, units: UNITS }, orderBy: { name: 'asc' }, take: take - picked.length,
      });
      picked.push(...more.map(withV));
    }
    return picked;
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
    const r = await this.db.itemImage.upsert({ where: { activityId_itemId: { activityId: act(), itemId: id } }, create: { itemId: id, data, activityId: act() }, update: { data } });
    return { ok: true, v: r.updatedAt.getTime() };
  }
  @Need('items_edit') @Delete(':id/image') async clearImage(@Param('id', ParseIntPipe) id: number) {
    await this.db.itemImage.deleteMany({ where: { itemId: id } });
    return { ok: true };
  }
  /** Replace the extra selling units of a piece item. Each: name (free text), factor (base units inside it), price, optional barcode. */
  @Need('items_edit') @Put(':id/units') async setUnits(@Param('id', ParseIntPipe) id: number, @Body() b: { units?: { name: string; factor: number; pricePiasters: number; barcode?: string }[] }) {
    await this.locked('priceEdit');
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
      const other = await this.db.item.findUnique({ where: { activityId_barcode: { activityId: act(), barcode: u.barcode } } }), ou = await this.db.itemUnit.findUnique({ where: { activityId_barcode: { activityId: act(), barcode: u.barcode } } });
      if (other || (ou && ou.itemId !== id)) fail(`باركود «${u.name}» مستخدم لصنف تاني.`, 'غيّر الباركود.');
      const p = parseScale(u.barcode, await this.scaleSettings());
      if (p) {
        const twin = await this.db.item.findFirst({ where: { scaleCode: p.scaleCode, unitType: 'WEIGHT', id: { not: id } }, select: { name: true } });
        if (twin) fail(`باركود «${u.name}» شكله كمان ملصق ميزان للصنف «${twin.name}».`, 'اختار باركود تاني للوحدة، أو غيّر كود الميزان بتاع الصنف التاني.');
      }
    }
    await this.db.$transaction([this.db.itemUnit.deleteMany({ where: { itemId: id } }), this.db.itemUnit.createMany({ data: clean.map(u => ({ ...u, itemId: id, activityId: act() })) })]);
    return this.db.itemUnit.findMany({ where: { itemId: id }, ...UNITS });
  }
  /** The weighed item a 13-digit code would also read as, if any. */
  private async scaleTwinOf(code: string) {
    const p = parseScale(code, await this.scaleSettings());
    if (!p) return null;
    return this.db.item.findFirst({ where: { scaleCode: p.scaleCode, unitType: 'WEIGHT' }, select: { id: true, name: true } });
  }
  /**
   * One code with two readings is a trap at the till: the product says one thing and the scale label says another.
   * The registered barcode is still the one the scanner is reading, so the till stops and names both items instead of
   * quietly selling one of them. Saving a new barcode or scale code that would create this is refused earlier.
   */
  private async refuseScaleTwin(code: string, itemId: number, itemName: string) {
    const twin = await this.scaleTwinOf(code);
    if (twin && twin.id !== itemId)
      fail(`الكود «${code}» مسجل باركود للصنف «${itemName}»، وكمان شكله ملصق ميزان للصنف «${twin.name}».`,
        'غيّر الباركود من كارت الصنف، أو غيّر كود الميزان بتاع الصنف التاني، وبعدها امسح الكود تاني.', 409);
  }
  /** The scale's settings as the owner saved them. */
  private async scaleSettings() {
    const rows = await this.db.setting.findMany({ where: { key: { in: ['scalePrefix', 'scaleCodeLen', 'scaleWeightLen', 'scaleDecimals', 'scaleMode'] } } });
    return scaleCfg(Object.fromEntries(rows.map(r => [r.key, r.value])));
  }
  /** Settings screen: type a label's digits and see which item and weight the till would read. */
  @Get('scale/test') async scaleTest(@Query('code') code?: string) {
    const c = (code ?? '').trim();
    const p = parseScale(c, await this.scaleSettings());
    if (!p) return { ok: false, why: 'الرقم ده مش على شكل ملصق الميزان. لازم 13 رقم وبيبدأ بالبداية اللي في الإعدادات.' };
    const item = await this.db.item.findFirst({ where: { scaleCode: p.scaleCode, unitType: 'WEIGHT' }, select: { id: true, name: true, active: true, pricePiasters: true } });
    const found = item && item.active ? { id: item.id, name: item.name } : null;
    if (p.weightGrams !== undefined) return { ok: true, scaleCode: p.scaleCode, weightGrams: p.weightGrams, item: found };
    // a price label: the weight the till will use comes from the item's current kilo price
    const grams = found ? gramsForPrice(p.pricePiasters ?? 0, item!.pricePiasters) : undefined;
    return { ok: true, scaleCode: p.scaleCode, pricePiasters: p.pricePiasters, weightGrams: grams, item: found };
  }
  /**
   * The till's barcode lookup. Order matters and is the whole point:
   * 1. the code as written on a product — the item's own barcode, then a carton/roll barcode;
   * 2. only if no item and no unit carries it, a scale label — and only when a weighed item really has that scale
   *    code. Anything else is an ordinary unregistered barcode, never a different item read off a scale.
   */
  @Get('barcode/:code') async byBarcode(@Param('code') codeIn: string) {
    // the scanner types Latin digits; the same barcode typed with Arabic-Indic digits means the same thing
    const code = digitsLatin(String(codeIn ?? '')).trim();
    const i = await this.db.item.findUnique({ where: { activityId_barcode: { activityId: act(), barcode: code } }, include: { image: IMG, units: UNITS } });
    if (i) {
      if (!i.active) fail('الباركود ده مش مسجل.', 'اكتب الصنف الأول من شاشة الأصناف أو اضغط «إضافة سريعة».', 404);
      await this.refuseScaleTwin(code, i.id, i.name);
      return withV(i);
    }
    // a carton/roll barcode: the same item, already set to sell in that unit
    const u = await this.db.itemUnit.findUnique({ where: { activityId_barcode: { activityId: act(), barcode: code } }, include: { item: { include: { image: IMG, units: UNITS } } } });
    if (u && u.item.active) {
      await this.refuseScaleTwin(code, u.itemId, u.item.name);
      return { ...withV(u.item), sellUnit: { id: u.id, name: u.name, factor: u.factor, pricePiasters: u.pricePiasters } };
    }

    const scanned = parseScale(code, await this.scaleSettings());
    const w = scanned
      ? await this.db.item.findFirst({ where: { scaleCode: scanned.scaleCode, unitType: 'WEIGHT', active: true }, include: { image: IMG, units: UNITS } })
      : null;
    if (scanned && w) {
      if (scanned.weightGrams !== undefined) {
        if (scanned.weightGrams <= 0) fail('الملصق ده وزنه صفر.', 'وزّن الصنف على الميزان واطبع ملصق جديد.', 409);
        return { ...withV(w), scaleWeightGrams: scanned.weightGrams, viaScale: true };
      }
      // a price label: the weight is the price divided by the item's current kilo price
      if ((scanned.pricePiasters ?? 0) <= 0) fail('الملصق ده سعره صفر.', 'اطبع ملصق جديد من الميزان.', 409);
      if (w.pricePiasters <= 0) fail(`سعر كيلو «${w.name}» صفر.`, 'افتح كارت الصنف واكتب سعر الكيلو الأول، وبعدين امسح الملصق تاني.', 409);
      const grams = gramsForPrice(scanned.pricePiasters!, w.pricePiasters);
      if (grams <= 0) fail('سعر الملصق أقل من سعر جرام واحد.', 'راجع سعر الكيلو في كارت الصنف، أو اطبع ملصق جديد.', 409);
      return { ...withV(w), scaleWeightGrams: grams, viaScale: true };
    }
    // looks like a scale label but no weighed item carries that code: it is simply not registered
    fail('الباركود ده مش مسجل.', 'اكتب الصنف الأول من شاشة الأصناف أو اضغط «إضافة سريعة».', 404);
  }
  @Need('items_edit') @Post() async create(@Body() b: any) {
    await this.locked('addItem');
    this.check(b);
    const scaleCode = await this.scaleCodeOf(b);
    const supplierId = await this.supplierOf(b.supplierId);
    // the barcode is stored as it will be read back: trimmed, empty as none (update() has always done this)
    const barcode = ((b.barcode ?? '') + '').trim() || null;
    if (barcode && ((await this.db.item.findUnique({ where: { activityId_barcode: { activityId: act(), barcode } } })) || (await this.db.itemUnit.findUnique({ where: { activityId_barcode: { activityId: act(), barcode } } }))))
      fail('الباركود مستخدم لصنف تاني.', 'غيّر الباركود أو افتح الصنف الموجود وعدّله.');
    if (barcode) {
      const p = parseScale(barcode, await this.scaleSettings());
      // the item's own scale code is fine: that label and that barcode are the same item
      if (p && p.scaleCode !== scaleCode) {
        const twin = await this.scaleTwinOf(barcode);
        if (twin) fail(`الباركود «${barcode}» شكله كمان ملصق ميزان للصنف «${twin.name}».`, 'اختار باركود تاني، أو غيّر كود الميزان بتاع الصنف التاني.');
      }
    }
    return this.db.item.create({ data: { activityId: act(),  name: b.name, code: (b.code ?? '').trim() || null, barcode, unit: b.unitType === 'WEIGHT' ? 'كجم' : (b.unit ?? 'قطعة'), unitType: b.unitType === 'WEIGHT' ? 'WEIGHT' : 'PIECE', categoryId: b.categoryId ?? null,
      costPiasters: b.costPiasters ?? 0, pricePiasters: b.pricePiasters, wholesalePricePiasters: this.wholesale(b.wholesalePricePiasters),
      minStock: b.minStock ?? 0, hasExpiry: b.hasExpiry === true, shelf: this.shelf(b.shelf), scaleCode, supplierId: supplierId ?? null,
      marginSalePct: this.marginPct(b.marginSalePct) ?? null, marginWholesalePct: this.marginPct(b.marginWholesalePct) ?? null,
      marginInstMonthlyPct: this.marginPct(b.marginInstMonthlyPct) ?? null, priceSource: this.priceSource(b.priceSource) ?? 'MANUAL' } });
  }
  /**
   * The code printed on a label. An item that already has a barcode keeps it untouched, so every label already
   * stuck on a shelf keeps scanning. An item without one gets a short code in the shop's chosen length, saved on
   * the item so the till knows it from then on.
   */
  @Need('items_edit') @Post(':id/label-code') async labelCodeFor(@Param('id', ParseIntPipe) id: number) {
    await this.locked('addItem');
    const it = await this.db.item.findUnique({ where: { id }, select: { id: true, barcode: true } });
    if (!it) fail('الصنف مش موجود.', 'حدّث القايمة.', 404);
    if (it!.barcode) return { barcode: it!.barcode, created: false };
    const rows = await this.db.setting.findMany({ where: { key: { in: ['labelCodeLen', 'scalePrefix'] } } });
    const m = new Map(rows.map(r => [r.key, r.value]));
    const len = LABEL_CODE_LENS.includes(Number(m.get('labelCodeLen'))) ? Number(m.get('labelCodeLen')) : 6;
    const prefix = m.get('scalePrefix') ?? '2';
    // taken = the code is already on an item or on a carton, so the generator must pick another one
    const taken = async (c: string) =>
      !!(await this.db.item.findUnique({ where: { activityId_barcode: { activityId: act(), barcode: c } }, select: { id: true } })) ||
      !!(await this.db.itemUnit.findUnique({ where: { activityId_barcode: { activityId: act(), barcode: c } }, select: { id: true } }));
    // two tills printing at the same moment could pick the same code: the second one just tries again
    for (let attempt = 0; attempt < 3; attempt++) {
      const code = await labelCode(len, prefix, taken);
      if (!code) break;
      try {
        const saved = await this.db.item.update({ where: { id }, data: { barcode: code } });
        return { barcode: saved.barcode, created: true };
      } catch (e: any) { if (e?.code !== 'P2002') throw e; }
    }
    fail('مقدرناش نجهّز باركود للملصق.', 'جرّب تطبع الملصق تاني، أو اكتب باركود للصنف بإيدك من كارت الصنف.');
  }
  /**
   * قوايم سعر الكمية: من ١٢ قطعة بسعر، ومن ٢٤ بسعر أقل. بترسل القايمة كاملة وبتستبدل القديمة،
   * وقايمة فاضية = رجوع للسعر العادي. مفيش شرائح = البيع زي ما هو بالظبط.
   */
  @Need('items_edit') @Put(':id/tiers') async setTiers(@Param('id', ParseIntPipe) id: number, @Body() b: { tiers?: { minQty?: number; pricePiasters?: number }[] }) {
    const item = await this.db.item.findUnique({ where: { id } });
    if (!item) fail('الصنف ده مش موجود.', 'حدّث القايمة.', 404);
    const rows = Array.isArray(b.tiers) ? b.tiers : [];
    if (rows.length > 10) fail('أقصى عدد شرائح سعر للصنف ١٠.', 'قلّل الشرائح، أو استخدم سعر الجملة.');
    const clean = rows.map(t => ({ minQty: Number(t.minQty), pricePiasters: Number(t.pricePiasters) }));
    for (const t of clean) {
      if (!Number.isInteger(t.minQty) || t.minQty < 2) fail('أقل كمية في الشريحة لازم تكون ٢ أو أكتر.', 'الكمية ١ سعرها هو سعر الصنف العادي.');
      if (!Number.isInteger(t.pricePiasters) || t.pricePiasters < 0) fail('سعر الشريحة غير صحيح.', 'اكتب السعر بالأرقام (مثال: 9.50).');
    }
    if (new Set(clean.map(t => t.minQty)).size !== clean.length) fail('في شريحتين بنفس أقل كمية.', 'خلي كل شريحة كمية مختلفة.');
    clean.sort((a, b2) => a.minQty - b2.minQty);
    await this.db.$transaction(async tx => {
      await tx.itemPriceTier.deleteMany({ where: { itemId: id } });
      if (clean.length) await tx.itemPriceTier.createMany({ data: clean.map(t => ({ activityId: act(), itemId: id, minQty: t.minQty, pricePiasters: t.pricePiasters })) });
    });
    return { itemId: id, tiers: clean };
  }

  @Need('items_edit') @Put(':id') async update(@Param('id', ParseIntPipe) id: number, @Body() b: any, @Req() r: any) {
    await this.locked('priceEdit');
    this.check(b);
    // One barcode per activity: editing an item to a barcode another item or
    // unit already carries is refused here, with the same words as create,
    // instead of failing on the database rule with an unreadable error.
    // The check reads the barcode as it will be stored: trimmed, empty as none.
    // Checking the raw value let ' 7001 ' pass and then collide on save.
    const barcode = b.barcode === undefined ? undefined : ((b.barcode ?? '').trim() || null);
    if (barcode) {
      const takenItem = await this.db.item.findFirst({ where: { activityId: act(), barcode, NOT: { id } }, select: { id: true } });
      const takenUnit = await this.db.itemUnit.findUnique({ where: { activityId_barcode: { activityId: act(), barcode } } });
      if (takenItem || takenUnit) fail('الباركود مستخدم لصنف تاني.', 'غيّر الباركود أو افتح الصنف الموجود وعدّله.');
      const twin = await this.scaleTwinOf(barcode);
      if (twin && twin.id !== id) fail(`الباركود «${barcode}» شكله كمان ملصق ميزان للصنف «${twin.name}».`, 'اختار باركود تاني، أو غيّر كود الميزان بتاع الصنف التاني.');
    }
    const scaleCode = b.scaleCode === undefined ? undefined : await this.scaleCodeOf({ ...b, unitType: b.unitType ?? (await this.db.item.findUnique({ where: { id }, select: { unitType: true } }))?.unitType }, id);
    if (b.active === false && !(r.user.perms ?? []).includes('items_delete')) fail('حذف الصنف لصاحب المحل فقط.', 'اطلب من صاحب المحل يوقف الصنف.', 403);
    const supplierId = b.supplierId === undefined ? undefined : await this.supplierOf(b.supplierId);
    // one read of the old values for the audit line: price, cost, min stock and on/off are all sensitive
    const before = (b.pricePiasters !== undefined || b.costPiasters !== undefined || b.minStock !== undefined || b.active !== undefined)
      ? await this.db.item.findUnique({ where: { id }, select: { pricePiasters: true, costPiasters: true, minStock: true, active: true } }) : null;
    const priceMoved = before !== null && b.pricePiasters !== undefined && before.pricePiasters !== b.pricePiasters;
    if (priceMoved) await this.db.itemPriceLog.create({ data: { activityId: act(), itemId: id, userId: r.user.sub, oldPiasters: before!.pricePiasters, newPiasters: b.pricePiasters, source: 'EDIT' } });
    const costMoved = before !== null && b.costPiasters !== undefined && before.costPiasters !== b.costPiasters;
    const done = await this.db.item.update({ where: { id }, data: { ...(priceMoved ? { priceChangedAt: new Date() } : {}), name: b.name, code: b.code === undefined ? undefined : ((b.code ?? '').trim() || null), barcode, unit: b.unitType === 'WEIGHT' ? 'كجم' : b.unit, unitType: b.unitType, categoryId: b.categoryId,
      costPiasters: b.costPiasters, pricePiasters: b.pricePiasters, wholesalePricePiasters: this.wholesale(b.wholesalePricePiasters),
      minStock: b.minStock, active: b.active, ...(b.hasExpiry === undefined ? {} : { hasExpiry: b.hasExpiry === true }), shelf: this.shelf(b.shelf), scaleCode, supplierId,
      marginSalePct: this.marginPct(b.marginSalePct), marginWholesalePct: this.marginPct(b.marginWholesalePct), marginInstMonthlyPct: this.marginPct(b.marginInstMonthlyPct),
      priceSource: this.priceSource(b.priceSource) } });
    const parts: string[] = [];
    if (priceMoved) parts.push(`السعر من ${before!.pricePiasters / 100} لـ ${b.pricePiasters / 100}`);
    if (costMoved) parts.push(`التكلفة من ${before!.costPiasters / 100} لـ ${b.costPiasters / 100}`);
    if (before && b.minStock !== undefined && before.minStock !== b.minStock) parts.push(`الحد الأدنى من ${before.minStock} لـ ${b.minStock}`);
    if (before && b.active !== undefined && before.active !== b.active) parts.push(b.active ? 'تشغيل الصنف' : 'إيقاف الصنف');
    // item_price stays the action for money changes so old filters keep working; anything else sensitive is item_edit
    if (parts.length) await audit(this.db, { userId: r.user.sub, action: priceMoved || costMoved ? 'item_price' : 'item_edit', ref: String(id), detail: `«${b.name}»: ${parts.join('، ')}`, amountPiasters: priceMoved ? b.pricePiasters : undefined });
    return done;
  }
  /** سجل تغيير السعر لصنف واحد (الأحدث الأول). */
  @Need('items_edit') @Get(':id/price-log') priceLog(@Param('id', ParseIntPipe) id: number) {
    return this.db.itemPriceLog.findMany({ where: { itemId: id }, orderBy: { id: 'desc' }, take: 50 });
  }

  /**
   * تعديل سعر البيع لمجموعة أصناف: نسبة، مبلغ ثابت، أو سعر بالهامش. preview=true بيرجّع القديم والجديد من غير ما يغيّر حاجة.
   * الهامش محتاج صلاحية «يشوف التكلفة». كل تغيير بيتسجل (مين، إمتى، من كام لكام).
   */
  @Need('items_edit') @Post('bulk-price') async bulkPrice(@Body() b: any, @Req() r: any) {
    await this.locked('priceEdit');
    const ids: number[] = Array.isArray(b?.ids) ? [...new Set<number>(b.ids.map(Number))] : [];
    if (!ids.length || ids.some(x => !Number.isInteger(x))) fail('مفيش أصناف متحددة.', 'علّم صنف واحد على الأقل وجرّب تاني.');
    if (ids.length > 2000) fail('عدد الأصناف كبير.', 'اختار أقل من 2000 صنف في المرة.');
    const mode = String(b.mode), value = Number(b.value), roundTo = [1, 25, 50, 100].includes(Number(b.roundTo)) ? Number(b.roundTo) : 1;
    if (!['PCT', 'ADD', 'MARGIN'].includes(mode)) fail('طريقة التعديل غير صحيحة.', 'اختار نسبة أو مبلغ أو هامش.');
    if (!Number.isFinite(value)) fail('القيمة غير صحيحة.', 'اكتب رقم.');
    const canCost = (r.user.perms ?? []).includes('cost');
    if (mode === 'MARGIN') {
      if (!canCost) fail('السعر بالهامش محتاج صلاحية «يشوف التكلفة».', 'اطلب من صاحب المحل الصلاحية، أو استخدم نسبة أو مبلغ.', 403);
      if (!(value > 0 && value < 90)) fail('الهامش غير صحيح.', 'اكتب هامش أكبر من 0 وأقل من 90.');
    }
    if (mode === 'PCT' && !(value > -90 && value <= 1000)) fail('النسبة غير صحيحة.', 'اكتب نسبة بين -90 و1000 (سالب = تخفيض).');
    if (mode === 'ADD' && !Number.isInteger(value)) fail('المبلغ غير صحيح.', 'اكتب المبلغ بالقروش كرقم صحيح (سالب = تخفيض).');
    const items = await this.db.item.findMany({ where: { id: { in: ids }, active: true }, include: { units: { select: { id: true } } } });
    if (items.length !== ids.length) fail('في أصناف مش موجودة أو متوقفة.', 'حدّث القايمة وجرّب تاني.', 409);
    const rows = items.sort((x, y) => x.name.localeCompare(y.name, 'ar')).map(i => {
      let n = mode === 'PCT' ? i.pricePiasters * (1 + value / 100) : mode === 'ADD' ? i.pricePiasters + value : i.costPiasters / (1 - value / 100);
      n = roundTo > 1 ? Math.round(n / roundTo) * roundTo : Math.round(n);
      return { id: i.id, name: i.name, oldPiasters: i.pricePiasters, newPiasters: n, hasUnits: i.units.length > 0, cost: i.costPiasters };
    });
    const bad = rows.find(x => x.newPiasters <= 0);
    if (bad) fail(`السعر الجديد لـ«${bad.name}» بيطلع صفر أو أقل.`, 'قلّل التخفيض أو شيل الصنف ده من التحديد.');
    const changed = rows.filter(x => x.newPiasters !== x.oldPiasters);
    const view = rows.map(x => ({ id: x.id, name: x.name, oldPiasters: x.oldPiasters, newPiasters: x.newPiasters, changed: x.newPiasters !== x.oldPiasters,
      ...(canCost ? { marginPct: x.newPiasters > 0 ? Math.round(((x.newPiasters - x.cost) / x.newPiasters) * 1000) / 10 : null } : {}) }));
    const unitsNote = changed.filter(x => x.hasUnits).length;
    if (b.preview !== false) return { preview: true, count: changed.length, unitsNotChanged: unitsNote, rows: view };
    await this.db.$transaction(async tx => {
      for (const x of changed) {
        await tx.item.update({ where: { id: x.id }, data: { pricePiasters: x.newPiasters, priceChangedAt: new Date() } });
        await tx.itemPriceLog.create({ data: { activityId: act(), itemId: x.id, userId: r.user.sub, oldPiasters: x.oldPiasters, newPiasters: x.newPiasters, source: 'BULK' } });
      }
    });
    if (changed.length) await audit(this.db, { userId: r.user.sub, action: 'item_price', detail: `تعديل أسعار جماعي: ${changed.length} صنف (التفاصيل في سجل السعر بتاع كل صنف)` });
    return { preview: false, count: changed.length, unitsNotChanged: unitsNote, rows: view };
  }

  /**
   * أسعار الجملة اللي البرنامج كان بيحسبها لوحده. شاشة الصنف كانت بتكتب في خانة «سعر الجملة»
   * التكلفة × نسبة الجملة أول ما التكلفة تتكتب. وأسوأ من كده: خانة التكلفة كانت بتعتبر الخانة
   * «متلمستش» بمجرد إنها بقت مليانة، فأول رقم يتكتب في التكلفة بيثبّت السعر عليه — يعني تكلفة
   * 500 (بتتكتب 5 ثم 0 ثم 0) بتسيب سعر جملة 5.75، وهو 5 × 1.15. النتيجة: الصنف بيتخزن له سعر
   * جملة محدش طلبه، والبيع بالجملة بيستخدمه بدل ما يرجع لسعر القطاعي.
   *
   * الأداة دي بتلاقي الصنف اللي سعر جملته = التكلفة × النسبة (اتكتبت مرة واحدة)، أو = أول جزء من
   * أرقام التكلفة × النسبة (اتكتبت رقم رقم) — مش رقم مكتوب بإيد. بترجّع القايمة للمراجعة الأول
   * (بالقديم والصح)، والقرار للمستخدم: apply='clear' يرجّعه صفر («مفيش سعر جملة» فيرجع للقطاعي
   * وقت البيع)، أو apply='fix' يكتب السعر الصح (التكلفة × نسبة الجملة الحالية).
   * مفيش أي خانة تانية بتتلمس، ومفيش حاجة بتتنفذ لوحدها: التنفيذ محتاج apply صريح.
   */
  @Need('items_edit') @Post('wholesale-auto') async wholesaleAuto(@Body() b: { apply?: 'clear' | 'fix' }, @Req() r: any) {
    await this.locked('priceEdit');
    const settings = await marginSettings(this.db);
    const rows = await this.db.item.findMany({ where: { wholesalePricePiasters: { gt: 0 } },
      select: { id: true, name: true, costPiasters: true, wholesalePricePiasters: true, marginWholesalePct: true }, orderBy: { name: 'asc' } });
    const auto = rows.flatMap(i => {
      if (i.costPiasters <= 0) return [];
      const pct = pctOf(i.marginWholesalePct, settings.wholesale, PRICE_DEFAULTS.marginWholesalePct);
      const suggested = priceFromCost(i.costPiasters, pct);
      const full = suggested === i.wholesalePricePiasters;
      // نفس العيب وقت الكتابة رقم رقم: القيمة اتثبتت على أول جزء من التكلفة
      const partial = !full && costPrefixes(i.costPiasters).some(p => priceFromCost(p, pct) === i.wholesalePricePiasters);
      if (!full && !partial) return [];
      return [{ id: i.id, name: i.name, costPiasters: i.costPiasters, wholesalePiasters: i.wholesalePricePiasters,
        suggestedPiasters: suggested, from: full ? 'full' : 'partial' }];
    });
    const view = () => auto.slice(0, 500);
    // الحذف أو التصحيح محتاجين apply صريح؛ أي حاجة تانية بترجّع القايمة بس
    if (b?.apply !== 'clear' && b?.apply !== 'fix')
      return { applied: false, count: auto.length, items: view(), truncated: auto.length > 500 };
    if (!auto.length) return { applied: true, action: b.apply, count: 0, changed: 0, items: [] };
    await this.db.$transaction(async tx => {
      for (const i of auto)
        await tx.item.update({ where: { id: i.id }, data: { wholesalePricePiasters: b.apply === 'clear' ? 0 : i.suggestedPiasters } });
    });
    const what = b.apply === 'clear' ? 'مسح سعر الجملة المحسوب تلقائياً من' : 'كتب سعر الجملة الصح (التكلفة × نسبة الجملة) لـ';
    await audit(this.db, { userId: r.user.sub, action: 'item_price', detail: `${what} ${auto.length} صنف` });
    return { applied: true, action: b.apply, count: auto.length, changed: auto.length, items: view(), truncated: auto.length > 500 };
  }

  /** المورد المعتاد: فاضي = من غير مورد، وإلا لازم مورد موجود ومش موقوف. */
  private async supplierOf(v: any): Promise<number | null> {
    if (v === null || v === undefined || v === '') return null;
    const id = Number(v);
    const p = Number.isInteger(id) ? await this.db.party.findUnique({ where: { id } }) : null;
    if (!p || p.kind !== 'SUPPLIER' || !p.active) fail('المورد ده مش موجود.', 'اختار مورد من القايمة أو أضفه من شاشة الحسابات.', 404);
    return id;
  }

  private shelf(v: any) {
    const s = String(v ?? '').trim();
    if (s.length > 50) fail('اسم الرف طويل.', 'اكتب اسم أقصر من 50 حرف.');
    return s || null;
  }
  /** Hard delete only for an item that was never used; an item with history is deactivated instead. */
  @Need('items_delete') @Delete(':id') async remove(@Param('id', ParseIntPipe) id: number) {
    await this.locked('removeItem');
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
    const rows = moves.map(m => { const r = { at: m.at, type: m.type, qty: m.qty, note: m.note, refSaleId: m.refSaleId, party: '', balance: bal }; bal -= m.qty; return r; });
    // اسم العميل على حركة البيع واسم المورد على حركة الشراء، عشان كارت الصنف يتفلتر بالاسم
    const saleIds = [...new Set(rows.map(r => r.refSaleId).filter((v): v is number => v != null))];
    if (saleIds.length) {
      const ss = await this.db.sale.findMany({ where: { id: { in: saleIds } }, select: { id: true, party: { select: { name: true } } } });
      const byId = new Map(ss.map(s => [s.id, s.party?.name ?? '']));
      for (const r of rows) if (r.refSaleId != null) r.party = byId.get(r.refSaleId) ?? '';
    }
    const purNo = (note?: string | null) => Number(/فاتورة شراء\s+(\d+)/.exec(note ?? '')?.[1] ?? 0);
    const purNums = [...new Set(rows.map(r => purNo(r.note)).filter(n => n > 0))];
    if (purNums.length) {
      const pp = await this.db.purchase.findMany({ where: { number: { in: purNums } }, select: { number: true, supplier: { select: { name: true } } } });
      const byNo = new Map(pp.map(p => [p.number, p.supplier?.name ?? '']));
      for (const r of rows) { const n = purNo(r.note); if (n) r.party = byNo.get(n) ?? ''; }
    }
    const sales = await this.db.saleLine.findMany({ where: { itemId: id, sale: { at: { gte: start, lt: end }, status: { not: 'VOID' } } }, orderBy: [{ sale: { number: 'desc' } }],
      include: { sale: { select: { number: true, at: true, discountPiasters: true, subtotalPiasters: true, party: { select: { name: true } }, user: { select: { fullName: true } } } } } });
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
        seller: l.sale.user?.fullName ?? '', customer: l.sale.party?.name ?? '' })),
      totals: { soldQty, salesPiasters, costPiasters, profitPiasters: salesPiasters - costPiasters, purchasedQty: purchased.reduce((a, l) => a + l.qty, 0), purchasedPiasters: purchased.reduce((a, l) => a + l.amountPiasters, 0) } };
  }
  /** سعر الجملة: صفر يعني الصنف مالوش سعر جملة، والبيع بالجملة بيرجع لسعر القطاعي. */
  private wholesale(v: any) {
    if (v === undefined || v === null || v === '') return 0;
    const n = Number(v);
    if (!Number.isInteger(n) || n < 0 || n > 1_000_000_000) fail('سعر الجملة غير صحيح.', 'اكتب سعر الجملة بالأرقام (صفر أو أكبر)، أو سيبه فاضي لو الصنف مالوش سعر جملة.');
    return n;
  }
  /** «كود الميزان»: digits only, as many as the settings say, for a weighed item, and never shared by two items. */
  private async scaleCodeOf(b: any, id?: number): Promise<string | null> {
    const v = String(b.scaleCode ?? '').trim();
    if (!v) return null;
    const c = await this.scaleSettings();
    if (b.unitType !== 'WEIGHT') fail('كود الميزان للأصناف الموزونة بس.', 'اختار نوع الصنف «بالوزن» أو سيب كود الميزان فاضي.');
    if (!/^\d+$/.test(v) || v.length !== c.codeLen) fail(`كود الميزان لازم ${c.codeLen} أرقام.`, `اكتب ${c.codeLen} أرقام بالظبط زي ما الميزان بيطبعها، أو غيّر العدد من الإعدادات.`);
    const other = await this.db.item.findFirst({ where: { scaleCode: v, ...(id ? { id: { not: id } } : {}) }, select: { name: true } });
    if (other) fail(`كود الميزان ده مستخدم لصنف «${other.name}».`, 'كل صنف موزون له كود ميزان مختلف.');
    // a 13-digit barcode already on the shelves that reads as this code would make one code mean two items
    const bars = await this.db.item.findMany({ where: { barcode: { not: null }, ...(id ? { id: { not: id } } : {}) }, select: { name: true, barcode: true } });
    for (const it of bars) {
      const p = parseScale(String(it.barcode), c);
      if (p && p.scaleCode === v) fail(`الباركود «${it.barcode}» بتاع الصنف «${it.name}» بيتقري كمان كملصق ميزان بالكود «${v}».`, 'اختار كود ميزان تاني، أو غيّر باركود الصنف التاني.');
    }
    const unitBars = await this.db.itemUnit.findMany({ where: { barcode: { not: null } }, select: { name: true, barcode: true, item: { select: { name: true } } } });
    for (const u of unitBars) {
      const p = parseScale(String(u.barcode), c);
      if (p && p.scaleCode === v) fail(`باركود الوحدة «${u.name}» بتاع «${u.item.name}» بيتقري كمان كملصق ميزان بالكود «${v}».`, 'اختار كود ميزان تاني، أو غيّر باركود الوحدة دي.');
    }
    return v;
  }
  /** نسبة الصنف: null = ياخد نسبة الإعدادات، ورقم صحيح من 0 لـ 500. undefined = سيبها زي ما هي. */
  private marginPct(v: any): number | null | undefined {
    if (v === undefined) return undefined;
    if (v === null || v === '') return null;
    const n = Number(v);
    if (!Number.isInteger(n) || n < 0 || n > 500) fail('نسبة الصنف غير صحيحة.', 'اكتب رقم صحيح من 0 إلى 500، أو سيبها فاضية تاخد نسبة الإعدادات.');
    return n;
  }

  /** أسعار التقسيط اللي شاشة البيع بتعرضها قبل الدفع: نفس حساب السيرفر وقت البيع بالظبط،
   *  ومن غير ما الكاشير يشوف التكلفة اللي السعر محسوب منها. */
  @NeedAny('sell', 'reports') @Post('instalment-prices') async instalmentPrices(@Body() b: { months?: number; itemIds?: number[]; unitIds?: number[] }) {
    const months = b?.months;
    if (!Number.isInteger(months) || (months as number) < 1 || (months as number) > 60)
      fail('عدد شهور التقسيط غير صحيح.', 'اختار عدد شهور من 1 إلى 60.');
    const setting = (await this.db.setting.findUnique({ where: { key: 'marginInstMonthlyPct' } }))?.value;
    const ids = (b?.itemIds ?? []).filter(x => Number.isInteger(x));
    const unitIds = (b?.unitIds ?? []).filter(x => Number.isInteger(x));
    // الأساس سعر البيع (الكاش) بتاع الصنف أو الوحدة، مش التكلفة
    const items = ids.length ? await this.db.item.findMany({ where: { id: { in: ids } }, select: { id: true, pricePiasters: true, marginInstMonthlyPct: true } }) : [];
    const units = unitIds.length ? await this.db.itemUnit.findMany({ where: { id: { in: unitIds } }, select: { id: true, itemId: true, pricePiasters: true } }) : [];
    const byId = new Map(items.map(i => [i.id, i]));
    const priceOf = (sale: number, itemPct: number | null) => instalmentPrice(sale, pctOf(itemPct, setting, PRICE_DEFAULTS.marginInstMonthlyPct), months as number);
    return { months, rows: [
      ...items.map(i => ({ itemId: i.id, unitId: null as number | null, pricePiasters: priceOf(i.pricePiasters, i.marginInstMonthlyPct) })),
      ...units.flatMap(u => { const it = byId.get(u.itemId); return it ? [{ itemId: u.itemId, unitId: u.id as number | null, pricePiasters: priceOf(u.pricePiasters, it.marginInstMonthlyPct) }] : []; }),
    ] };
  }

  /** مصدر سعر البيع: AUTO = محسوب من النسبة (يتحدث مع التكلفة)، MANUAL = محدد بإيد (مايتلمسش). */
  private priceSource(v: any): string | undefined {
    if (v === undefined) return undefined;
    const s = String(v).toUpperCase();
    if (s !== 'AUTO' && s !== 'MANUAL') fail('مصدر سعر الصنف غير صحيح.', 'اختار «محسوب من النسبة» أو «محدد بإيد».');
    return s;
  }

  private check(b: any) {
    if (!b.name?.trim()) fail('اسم الصنف فاضي.', 'اكتب اسم الصنف.');
    if (!Number.isInteger(b.pricePiasters) || b.pricePiasters < 0) fail('سعر البيع غير صحيح.', 'اكتب سعر بيع صفر أو أكبر.');
  }
}
