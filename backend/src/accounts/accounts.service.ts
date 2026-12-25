import { Injectable } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { PrismaService } from '../prisma.service';
import { activityId as act } from '../common/activity-context';
import { fail } from '../common/errors';
import { audit } from '../common/audit';

export type AccountType = 'SAFE' | 'BANK';
const TYPE_NAME: Record<AccountType, string> = { SAFE: 'خزنة', BANK: 'حساب بنكي' };
const MAX = 1_000_000_000_00; // سقف أي حركة: مليار جنيه، حماية من رقم غلط

/**
 * الخزنة والبنك: قايمة حسابات، لكل واحد اسم ونوع ورصيد وحركات.
 * قاعدة صارمة: الرصيد ماينزلش تحت الصفر أبدًا، والقرار هنا في السيرفر مش في الشاشة —
 * الحجز بيتم بشرط على الرصيد في نفس جملة التحديث، فجهازين في نفس اللحظة مايقدروش يعدّوا الاتنين.
 */
@Injectable()
export class AccountsService {
  constructor(private db: PrismaService) {}

  private check(amount: unknown): number {
    if (typeof amount !== 'number' || !Number.isInteger(amount) || amount <= 0 || amount > MAX)
      fail('المبلغ غير صحيح.', 'اكتب مبلغ أكبر من صفر بالأرقام (جنيه وقروش).');
    return amount as number;
  }

  private cleanName(name: unknown): string {
    const n = String(name ?? '').trim().slice(0, 40);
    if (n.length < 2) fail('اسم الحساب مطلوب.', 'اكتب اسم واضح للحساب (مثلاً: الخزنة، بنك مصر).');
    return n;
  }

  /** أول استخدام: خزنة وبنك جاهزين برصيد صفر، عشان الشاشة تبقى مفهومة من أول يوم. */
  async ensureDefaults() {
    const n = await this.db.moneyAccount.count();
    if (n > 0) return;
    await this.db.moneyAccount.createMany({ data: [
      { activityId: act(), type: 'SAFE', name: 'الخزنة' },
      { activityId: act(), type: 'BANK', name: 'البنك' },
    ] });
  }

  async list() {
    await this.ensureDefaults();
    const accounts = await this.db.moneyAccount.findMany({ where: { active: true }, orderBy: [{ type: 'asc' }, { id: 'asc' }] });
    const moves = await this.db.accountMove.groupBy({ by: ['accountId', 'kind'], _sum: { amountPiasters: true } });
    return accounts.map(a => ({
      id: a.id, type: a.type, typeName: TYPE_NAME[a.type as AccountType] ?? a.type, name: a.name, balancePiasters: a.balancePiasters,
      inPiasters: moves.find(m => m.accountId === a.id && m.kind === 'IN')?._sum.amountPiasters ?? 0,
      outPiasters: moves.find(m => m.accountId === a.id && m.kind === 'OUT')?._sum.amountPiasters ?? 0,
    }));
  }

  async create(type: unknown, name: unknown) {
    if (type !== 'SAFE' && type !== 'BANK') fail('نوع الحساب غير صحيح.', 'اختار خزنة أو حساب بنكي.');
    const n = this.cleanName(name);
    const same = await this.db.moneyAccount.findFirst({ where: { type: type as string, name: n, active: true } });
    if (same) fail(`فيه ${TYPE_NAME[type as AccountType]} بالاسم ده.`, 'اختار اسم تاني أو استخدم اللي موجود.');
    return this.db.moneyAccount.create({ data: { activityId: act(), type: type as string, name: n } });
  }

  /** الاسم بيتغيّر والحساب زي ما هو: الحركات والمستندات مربوطة برقمه مش باسمه. */
  async rename(id: number, name: unknown) {
    const a = await this.db.moneyAccount.findUnique({ where: { id } });
    if (!a || !a.active) fail('الحساب ده مش موجود.', 'حدّث القايمة.', 404);
    const n = this.cleanName(name);
    const same = await this.db.moneyAccount.findFirst({ where: { type: a!.type, name: n, active: true, id: { not: id } } });
    if (same) fail(`فيه ${TYPE_NAME[a!.type as AccountType]} بالاسم ده.`, 'اختار اسم تاني.');
    return this.db.moneyAccount.update({ where: { id }, data: { name: n } });
  }

  /** حذف الحساب: ممنوع لو عليه أي حركة — الحركات هي تاريخ الفلوس، مش بتتمسح. */
  async remove(id: number) {
    const a = await this.db.moneyAccount.findUnique({ where: { id } });
    if (!a || !a.active) fail('الحساب ده مش موجود.', 'حدّث القايمة.', 404);
    const n = await this.db.accountMove.count({ where: { accountId: id } });
    if (n > 0) fail(`«${a!.name}» عليه ${n} حركة، ومينفعش يتمسح.`, 'سيب الحساب زي ما هو، أو غيّر اسمه. الحساب اللي عليه حركات هو تاريخ الفلوس.', 409);
    if (a!.balancePiasters !== 0) fail(`«${a!.name}» فيه رصيد، ومينفعش يتمسح.`, 'اسحب الرصيد الأول، أو سيب الحساب.', 409);
    return this.db.moneyAccount.update({ where: { id }, data: { active: false } });
  }

  private async byId(id: unknown, tx: any = this.db): Promise<any> {
    const acc = await tx.moneyAccount.findUnique({ where: { id: Number(id) || 0 } });
    if (!acc || !acc.active) fail('اختار حساب من القايمة.', 'الحساب ده مش موجود أو اتشال.');
    return acc;
  }

  /**
   * سحب من حساب: بيتنفّذ جوه معاملة اللي بيصرفه (فاتورة شراء، مصروف، حركة بإيد).
   * الحجز مشروط بالرصيد في نفس الجملة، فمستحيل ينزل تحت الصفر حتى لو جهازين سحبوا في نفس اللحظة.
   */
  async draw(tx: Prisma.TransactionClient, accountId: number, amount: number, reason: string, refType: string, refId: number | null, userId: number, extra: { at?: Date; transferId?: number } = {}) {
    const money = this.check(amount);
    const acc = await this.byId(accountId, tx);
    const r = await tx.moneyAccount.updateMany({ where: { id: acc.id, balancePiasters: { gte: money } }, data: { balancePiasters: { decrement: money } } });
    if (r.count === 0) {
      const now = (await tx.moneyAccount.findUnique({ where: { id: acc.id } }))?.balancePiasters ?? acc.balancePiasters;
      const missing = money - now;
      fail(`الرصيد في «${acc.name}» مش كفاية.`, `الرصيد ${(now / 100).toFixed(2)} والمطلوب ${(money / 100).toFixed(2)}، الناقص ${(missing / 100).toFixed(2)}. قلّل المبلغ، أو ادفع من حساب تاني، أو اودع في «${acc.name}» الأول.`, 409);
    }
    return tx.accountMove.create({ data: { activityId: act(), accountId: acc.id, kind: 'OUT', amountPiasters: money, reason, refType, refId, userId,
      ...(extra.at ? { at: extra.at } : {}), ...(extra.transferId ? { transferId: extra.transferId } : {}) } });
  }

  /** إيداع في حساب (قفل وردية، أو حركة بإيد). */
  async deposit(tx: Prisma.TransactionClient, accountId: number, amount: number, reason: string, refType: string, refId: number | null, userId: number, extra: { at?: Date; transferId?: number } = {}) {
    const money = this.check(amount);
    const acc = await this.byId(accountId, tx);
    await tx.moneyAccount.update({ where: { id: acc.id }, data: { balancePiasters: { increment: money } } });
    return tx.accountMove.create({ data: { activityId: act(), accountId: acc.id, kind: 'IN', amountPiasters: money, reason, refType, refId, userId,
      ...(extra.at ? { at: extra.at } : {}), ...(extra.transferId ? { transferId: extra.transferId } : {}) } });
  }

  /** حركة بإيد من الشاشة: إيداع أو سحب، بسبب مكتوب. */
  async manual(userId: number, accountId: unknown, direction: unknown, amount: unknown, reason: unknown) {
    const why = String(reason ?? '').trim();
    if (why.length < 2) fail('السبب مطلوب.', 'اكتب سبب الحركة (مثلاً: رصيد افتتاحي، إيداع من الدرج، سداد مورد).');
    if (why.length > 200) fail('السبب طويل.', 'اكتبه في أقل من 200 حرف.');
    if (direction !== 'IN' && direction !== 'OUT') fail('نوع الحركة غير صحيح.', 'اختار إيداع أو سحب.');
    const id = Number(accountId) || 0;
    const money = this.check(amount);
    const mv = await this.db.$transaction(async (tx) => direction === 'IN'
      ? this.deposit(tx, id, money, why, 'MANUAL', null, userId)
      : this.draw(tx, id, money, why, 'MANUAL', null, userId));
    const acc = await this.db.moneyAccount.findUnique({ where: { id } });
    await audit(this.db, { userId, action: direction === 'IN' ? 'account_in' : 'account_out', detail: `${acc?.name ?? id}: ${why}`, amountPiasters: money });
    return mv;
  }

  /**
   * تحويل بين أي حسابين: مستند واحد بطرفين — سحب من المصدر وإيداع في المستلم، مربوطين ببعض.
   * المصدر ماينزلش تحت الصفر (نفس الحجز المشروط)، والتحويل مش مصروف ولا إيراد:
   * مابيلمسش الربح ولا المبيعات ولا المصروفات، الفلوس بتتنقل بين مكانين بس.
   */
  async transfer(userId: number, fromId: unknown, toId: unknown, amount: unknown, reason: unknown, date?: string) {
    const from = Number(fromId) || 0, to = Number(toId) || 0;
    if (!from || !to) fail('اختار الحساب اللي بيتحول منه واللي بيتحول له.', 'الحسابين مطلوبين للتحويل.');
    if (from === to) fail('مش ممكن تحوّل الحساب لنفسه.', 'اختار حساب تاني للتحويل.');
    const why = String(reason ?? '').trim();
    if (why.length < 2) fail('السبب مطلوب.', 'اكتب سبب التحويل (مثلاً: توريد نقدية للبنك).');
    if (why.length > 200) fail('السبب طويل.', 'اكتبه في أقل من 200 حرف.');
    const money = this.check(amount);
    let at = new Date();
    if (date) {
      if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) fail('التاريخ غير صحيح.', 'اختار التاريخ من التقويم.');
      const d = new Date(`${date}T12:00:00`);
      if (isNaN(d.getTime())) fail('التاريخ غير صحيح.', 'اختار التاريخ من التقويم.');
      at = d;
    }
    return this.db.$transaction(async tx => {
      const doc = await tx.accountTransfer.create({ data: { activityId: act(), at, fromAccountId: from, toAccountId: to, amountPiasters: money, reason: why, userId } });
      await this.draw(tx, from, money, why, 'TRANSFER', doc.id, userId, { at, transferId: doc.id });
      await this.deposit(tx, to, money, why, 'TRANSFER', doc.id, userId, { at, transferId: doc.id });
      await audit(this.db, { userId, action: 'account_transfer', detail: why, amountPiasters: money });
      return doc;
    });
  }

  /** التحويلات في فترة: الطرفين بأسماء حساباتهم. */
  async transfers(where: any) {
    const docs = await this.db.accountTransfer.findMany({ where, orderBy: { id: 'desc' }, take: 200 });
    const ids = [...new Set(docs.flatMap(d => [d.fromAccountId, d.toAccountId]))];
    const accs = new Map((ids.length ? await this.db.moneyAccount.findMany({ where: { id: { in: ids } } }) : []).map(a => [a.id, a.name]));
    return docs.map(d => ({ ...d, fromName: accs.get(d.fromAccountId) ?? '—', toName: accs.get(d.toAccountId) ?? '—' }));
  }

  /** كشف حساب واحد: حركاته من الأحدث، ومجموع الإيداع والسحب. */
  async statement(accountId: unknown, from?: string, to?: string) {
    const acc = await this.byId(accountId);
    const where: any = { accountId: acc.id };
    const fromAt = from ? new Date(from) : null;
    const toAt = to ? new Date(to) : null;
    if (fromAt && !isNaN(fromAt.getTime())) where.at = { ...(where.at ?? {}), gte: fromAt };
    if (toAt && !isNaN(toAt.getTime())) where.at = { ...(where.at ?? {}), lte: toAt };
    const moves = await this.db.accountMove.findMany({ where, orderBy: { id: 'desc' }, take: 500 });
    const inSum = moves.filter(m => m.kind === 'IN').reduce((a, m) => a + m.amountPiasters, 0);
    const outSum = moves.filter(m => m.kind === 'OUT').reduce((a, m) => a + m.amountPiasters, 0);
    return { id: acc.id, name: acc.name, type: acc.type, typeName: TYPE_NAME[acc.type as AccountType] ?? acc.type,
      balancePiasters: acc.balancePiasters, inPiasters: inSum, outPiasters: outSum, moves };
  }
}
