import { BadRequestException, Body, Controller, Get, Post, Req } from '@nestjs/common';
import { PrismaService } from '../prisma.service';


/** The name a shop's first activity gets when it has none yet. */
export const DEFAULT_ACTIVITY = 'المحل الرئيسي';

/**
 * The activities of this shop. One control in the app switches between them; a shop with one
 * activity never sees it. Every other route carries the chosen activity in `x-activity`.
 */
@Controller('activities')
export class ActivitiesController {
  constructor(private db: PrismaService) {}

  /** The list, and which one the caller is on. Never needs an activity of its own. */
  @Get()
  async list(@Req() req: any) {
    let rows = await this.db.activity.findMany({ orderBy: { id: 'asc' } });
    if (rows.length === 0) {
      // A brand-new shop must be usable at once: its first activity is created here instead of waiting
      // for the owner to find the setting, so the very first item can be added without any setup step.
      rows = [await this.db.activity.create({ data: { name: DEFAULT_ACTIVITY } })];
    }
    const asked = Number(req.headers?.['x-activity']);
    const current = rows.some(r => r.id === asked) ? asked : rows[0]?.id ?? null;
    return { activities: rows, current, multiple: rows.length > 1 };
  }

  @Post()
  async create(@Body() b: { name?: string }, @Req() req: any) {
    if (req.user?.role !== 'OWNER') throw new BadRequestException('إضافة نشاط جديد صلاحية المالك بس.');
    const name = (b?.name ?? '').trim();
    if (!name) throw new BadRequestException('اكتب اسم النشاط الأول. مثال: فرع المهندسين.');
    if (name.length > 40) throw new BadRequestException('اسم النشاط طويل. خليه أقل من 40 حرف.');
    const dup = await this.db.activity.findFirst({ where: { name } });
    if (dup) throw new BadRequestException('فيه نشاط بنفس الاسم. اختار اسم تاني.');
    return { ok: true, activity: await this.db.activity.create({ data: { name } }) };
  }

  /** Renaming is safe: the id never changes, so nothing has to be re-linked. */
  @Post('rename')
  async rename(@Body() b: { id?: number; name?: string }, @Req() req: any) {
    if (req.user?.role !== 'OWNER') throw new BadRequestException('تعديل اسم النشاط صلاحية المالك بس.');
    const id = Number(b?.id);
    const name = (b?.name ?? '').trim();
    if (!Number.isInteger(id) || id <= 0) throw new BadRequestException('النشاط مش محدد. اختار النشاط من القائمة وجرّب تاني.');
    if (!name) throw new BadRequestException('اكتب اسم النشاط الأول.');
    const dup = await this.db.activity.findFirst({ where: { name, id: { not: id } } });
    if (dup) throw new BadRequestException('فيه نشاط تاني بنفس الاسم. اختار اسم مختلف.');
    if (!(await this.db.activity.findUnique({ where: { id } }))) throw new BadRequestException('النشاط ده مش موجود. اعمل تحديث للصفحة وجرّب تاني.');
    return { ok: true, activity: await this.db.activity.update({ where: { id }, data: { name } }) };
  }
}
