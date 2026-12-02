import { Body, Controller, Delete, Get, Param, ParseIntPipe, Post } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { activityId as act } from '../common/activity-context';
import { Need } from '../auth/guard';
import { fail } from '../common/errors';

@Controller('categories')
export class CategoriesController {
  constructor(private db: PrismaService) {}
  @Get() list() { return this.db.category.findMany({ orderBy: { name: 'asc' } }); }
  @Need('items_edit') @Post() async create(@Body() b: { name: string }) {
    const name = b.name?.trim();
    if (!name) fail('اسم التصنيف فاضي.', 'اكتب اسم التصنيف.');
    if (await this.db.category.findUnique({ where: { activityId_name: { activityId: act(), name } } })) fail('التصنيف ده موجود قبل كده.', 'اختار اسم تاني أو استخدم الموجود.');
    return this.db.category.create({ data: { activityId: act(),  name } });
  }
  @Need('items_edit') @Delete(':id') async remove(@Param('id', ParseIntPipe) id: number) {
    // items keep existing, they just become uncategorised
    await this.db.item.updateMany({ where: { categoryId: id }, data: { categoryId: null } });
    await this.db.category.delete({ where: { id } });
    return { ok: true };
  }
}
