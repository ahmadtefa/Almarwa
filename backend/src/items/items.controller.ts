import { Body, Controller, Get, Param, ParseIntPipe, Post, Put, Query, Req } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { Need } from '../auth/guard';
import { can } from '../auth/permissions';
import { fail } from '../common/errors';

@Controller('items')
export class ItemsController {
  constructor(private db: PrismaService) {}

  @Get() list(@Query('q') q?: string, @Query('categoryId') categoryId?: string) {
    return this.db.item.findMany({ include: { category: true }, where: { active: true, ...(categoryId ? { categoryId: Number(categoryId) } : {}), ...(q ? { OR: [
      { name: { contains: q, mode: 'insensitive' } }, { barcode: q }] } : {}) }, orderBy: { name: 'asc' }, take: 50 });
  }
  @Get('barcode/:code') async byBarcode(@Param('code') code: string) {
    const i = await this.db.item.findUnique({ where: { barcode: code } });
    if (!i || !i.active) fail('الباركود ده مش مسجل.', 'اكتب الصنف الأول من شاشة الأصناف أو اضغط «إضافة سريعة».', 404);
    return i;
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
