import { Body, Controller, Delete, Get, Param, ParseIntPipe, Post, Query, Req } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { activityId as act } from '../common/activity-context';
import { Need } from '../auth/guard';
import { fail } from '../common/errors';
import { AccountsService } from '../accounts/accounts.service';

const DEFAULTS = ['إيجار', 'مرتبات', 'مياه', 'كهرباء', 'إنترنت', 'مواصلات', 'صيانة', 'أخرى'];
const pad = (n: number) => String(n).padStart(2, '0');
const dayKey = (d: Date) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;

/** Simple expenses (rent, salaries, ...). Owner and manager only. Drawer expenses reduce the shift's expected cash. */
@Need('reports')
@Controller('expenses')
export class ExpensesController {
  constructor(private db: PrismaService, private accounts: AccountsService) {}

  private async categories() {
    if ((await this.db.expenseCategory.count()) === 0)
      await this.db.expenseCategory.createMany({ data: DEFAULTS.map(name => ({ name, activityId: act() })), skipDuplicates: true });
    return this.db.expenseCategory.findMany({ orderBy: { id: 'asc' } });
  }

  @Get('categories') cats() { return this.categories(); }

  @Post('categories') async addCat(@Body() b: { name?: string }) {
    const name = (b.name ?? '').trim();
    if (!name || name.length > 40) fail('اسم البند غير صحيح.', 'اكتب اسم قصير (حتى 40 حرف).');
    await this.categories();
    if (await this.db.expenseCategory.findUnique({ where: { activityId_name: { activityId: act(), name } } })) fail('البند ده موجود قبل كده.', 'اختاره من القايمة.', 409);
    return this.db.expenseCategory.create({ data: { activityId: act(),  name } });
  }

  @Get() async list(@Query('from') from?: string, @Query('to') to?: string) {
    const ok = (v?: string) => !v || /^\d{4}-\d{2}-\d{2}$/.test(v);
    if (!ok(from) || !ok(to)) fail('التاريخ غير صحيح.', 'اختار التاريخ من التقويم.');
    const now = new Date(), f = from ?? `${now.getFullYear()}-${pad(now.getMonth() + 1)}-01`, t = to ?? dayKey(now);
    const start = new Date(`${f}T00:00:00`), end = new Date(new Date(`${t}T00:00:00`).getTime() + 86400000);
    if (isNaN(start.getTime()) || isNaN(end.getTime()) || end <= start) fail('الفترة غير صحيحة.', 'اختار «من» قبل «إلى».');
    const rows = await this.db.expense.findMany({ where: { at: { gte: start, lt: end } }, include: { category: true }, orderBy: [{ at: 'desc' }, { id: 'desc' }] });
    const add = (m: Map<string, number>, k: string, v: number) => m.set(k, (m.get(k) ?? 0) + v);
    const cat = new Map<string, number>(), day = new Map<string, number>(), month = new Map<string, number>();
    for (const e of rows) { add(cat, e.category.name, e.amountPiasters); add(day, dayKey(e.at), e.amountPiasters); add(month, dayKey(e.at).slice(0, 7), e.amountPiasters); }
    const arr = (m: Map<string, number>, k: string) => [...m].sort().map(([key, totalPiasters]) => ({ [k]: key, totalPiasters }));
    // المصدر اللي الفلوس خرجت منه فعلًا: الدرج، أو حساب بالاسم، أو من برّه — كل مصروف مرة واحدة
    const accounts = await this.db.moneyAccount.findMany({ where: { active: true }, select: { id: true, name: true } });
    const nameOf = new Map(accounts.map(a => [a.id, a.name]));
    const src = new Map<string, number>();
    for (const e of rows) {
      const key = e.paidFromAccountId != null ? (nameOf.get(e.paidFromAccountId) ?? 'حساب') : e.fromDrawer ? 'من الدرج' : 'من برّه';
      src.set(key, (src.get(key) ?? 0) + e.amountPiasters);
    }
    return { from: f, to: t, rows, totalPiasters: rows.reduce((a, e) => a + e.amountPiasters, 0), byCategory: arr(cat, 'category'), byDay: arr(day, 'day'), byMonth: arr(month, 'month'),
      bySource: [...src.entries()].map(([source, piasters]) => ({ source, piasters })) };
  }

  @Post() async add(@Body() b: { date?: string; categoryId?: number; amountPiasters?: number; note?: string; fromDrawer?: boolean; paidFromAccountId?: number }, @Req() r: any) {
    await this.categories();
    if (!Number.isInteger(b.amountPiasters) || (b.amountPiasters as number) <= 0 || (b.amountPiasters as number) > 1_000_000_000)
      fail('المبلغ غير صحيح.', 'اكتب المبلغ بالأرقام (أكبر من صفر).');
    const cat = await this.db.expenseCategory.findUnique({ where: { id: Number(b.categoryId) || 0 } });
    if (!cat) fail('اختار بند المصروف.', 'اختار بند من القايمة أو أضف بند جديد.');
    if (b.date && !/^\d{4}-\d{2}-\d{2}$/.test(b.date)) fail('التاريخ غير صحيح.', 'اختار التاريخ من التقويم.');
    const at = b.date ? new Date(`${b.date}T12:00:00`) : new Date();
    if (isNaN(at.getTime())) fail('التاريخ غير صحيح.', 'اختار التاريخ من التقويم.');
    let shiftId: number | null = null;
    if (b.fromDrawer) {
      const s = await this.db.shift.findFirst({ where: { userId: r.user.sub, closedAt: null } });
      if (!s) fail('مفيش وردية مفتوحة عشان نخصم من الدرج.', 'افتح وردية الأول، أو اختار «مدفوع من برّه الدرج».');
      shiftId = s!.id;
    }
    // من الخزنة أو البنك: المصروف ينزل من رصيد الحساب في نفس المعاملة (ولو الرصيد مش كفاية مايتسجلش مصروف)
    const fromAccount = b.paidFromAccountId != null ? Number(b.paidFromAccountId) : null;
    if (fromAccount) {
      return this.db.$transaction(async tx => {
        const e = await tx.expense.create({ data: { activityId: act(),  at, categoryId: cat!.id, amountPiasters: b.amountPiasters as number,
          note: (b.note ?? '').trim().slice(0, 200) || null, fromDrawer: false, paidFromAccountId: fromAccount, shiftId: null, userId: r.user.sub } });
        await this.accounts.draw(tx, fromAccount, b.amountPiasters as number, `مصروف: ${cat!.name}`, 'EXPENSE', e.id, r.user.sub);
        return e;
      });
    }
    return this.db.expense.create({ data: { activityId: act(),  at, categoryId: cat!.id, amountPiasters: b.amountPiasters as number, note: (b.note ?? '').trim().slice(0, 200) || null, fromDrawer: !!b.fromDrawer, shiftId, userId: r.user.sub } });
  }

  @Delete(':id') async remove(@Param('id', ParseIntPipe) id: number) {
    const e = await this.db.expense.findUnique({ where: { id }, include: { shift: true } });
    if (!e) fail('المصروف ده مش موجود.', 'حدّث القايمة.', 404);
    if (e!.fromDrawer && e!.shift?.closedAt) fail('المصروف ده اتخصم من درج وردية اتقفلت.', 'مينفعش يتحذف بعد القفل عشان حساب الدرج ميبوظش. سجّل مصروف تصحيح لو لازم.', 409);
    await this.db.expense.delete({ where: { id } });
    return { ok: true };
  }
}
