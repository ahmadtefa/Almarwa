import { Body, Controller, Delete, Get, Param, ParseIntPipe, Post, Put, Query, Req } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { Need } from '../auth/guard';
import { can } from '../auth/permissions';
import { fail } from '../common/errors';

const withV = (i: any) => { const { image, ...rest } = i; return { ...rest, imageV: image ? image.updatedAt.getTime() : null }; };
const IMG = { select: { updatedAt: true } };

@Controller('items')
export class ItemsController {
  constructor(private db: PrismaService) {}

  @Get() list(@Query('q') q?: string, @Query('categoryId') categoryId?: string, @Query('limit') limit?: string) {
    const take = Math.min(Math.max(parseInt(limit ?? '', 10) || 50, 1), 1000);
    return this.db.item.findMany({ include: { category: true, image: IMG }, where: { active: true, ...(categoryId ? { categoryId: Number(categoryId) } : {}), ...(q ? { OR: [
      { name: { contains: q, mode: 'insensitive' } }, { barcode: q }] } : {}) }, orderBy: { name: 'asc' }, take }).then(r => r.map(withV));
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
  @Get('barcode/:code') async byBarcode(@Param('code') code: string) {
    const i = await this.db.item.findUnique({ where: { barcode: code }, include: { image: IMG } });
    if (!i || !i.active) fail('الباركود ده مش مسجل.', 'اكتب الصنف الأول من شاشة الأصناف أو اضغط «إضافة سريعة».', 404);
    return withV(i);
  }
  @Need('items_edit') @Post() async create(@Body() b: any) {
    this.check(b);
    if (b.barcode && (await this.db.item.findUnique({ where: { barcode: b.barcode } })))
      fail('الباركود مستخدم لصنف تاني.', 'غيّر الباركود أو افتح الصنف الموجود وعدّله.');
    return this.db.item.create({ data: { name: b.name, barcode: b.barcode || null, unit: b.unitType === 'WEIGHT' ? 'كجم' : (b.unit ?? 'قطعة'), unitType: b.unitType === 'WEIGHT' ? 'WEIGHT' : 'PIECE', categoryId: b.categoryId ?? null,
      costPiasters: b.costPiasters ?? 0, pricePiasters: b.pricePiasters, minStock: b.minStock ?? 0 } });
  }
  @Need('items_edit') @Put(':id') async update(@Param('id', ParseIntPipe) id: number, @Body() b: any, @Req() r: any) {
    this.check(b);
    if (b.active === false && !can(r.user.role, 'items_delete')) fail('حذف الصنف لصاحب المحل فقط.', 'اطلب من صاحب المحل يوقف الصنف.', 403);
    return this.db.item.update({ where: { id }, data: { name: b.name, barcode: b.barcode || null, unit: b.unitType === 'WEIGHT' ? 'كجم' : b.unit, unitType: b.unitType, categoryId: b.categoryId,
      costPiasters: b.costPiasters, pricePiasters: b.pricePiasters, minStock: b.minStock, active: b.active } });
  }
  private check(b: any) {
    if (!b.name?.trim()) fail('اسم الصنف فاضي.', 'اكتب اسم الصنف.');
    if (!Number.isInteger(b.pricePiasters) || b.pricePiasters < 0) fail('سعر البيع غير صحيح.', 'اكتب سعر بيع صفر أو أكبر.');
  }
}
