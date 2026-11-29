import { Body, Controller, Delete, Get, Param, ParseIntPipe, Post } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { OwnerOnly } from '../auth/guard';
import { fail } from '../common/errors';

@Controller('categories')
export class CategoriesController {
  constructor(private db: PrismaService) {}
  @Get() list() { return this.db.category.findMany({ orderBy: { name: 'asc' } }); }
  @OwnerOnly() @Post() async create(@Body() b: { name: string }) {
    const name = b.name?.trim();
    if (!name) fail('اسم التصنيف فاضي.', 'اكتب اسم التصنيف.');
    if (await this.db.category.findUnique({ where: { name } })) fail('التصنيف ده موجود قبل كده.', 'اختار اسم تاني أو استخدم الموجود.');
    return this.db.category.create({ data: { name } });
  }
  @OwnerOnly() @Delete(':id') async remove(@Param('id', ParseIntPipe) id: number) {
    // items keep existing, they just become uncategorised
    await this.db.item.updateMany({ where: { categoryId: id }, data: { categoryId: null } });
    await this.db.category.delete({ where: { id } });
    return { ok: true };
  }
}
