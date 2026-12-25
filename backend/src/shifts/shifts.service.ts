import { Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { activityId as act } from '../common/activity-context';
import { fail } from '../common/errors';
import { audit } from '../common/audit';
import { AccountsService } from '../accounts/accounts.service';

@Injectable()
export class ShiftsService {
  constructor(private db: PrismaService, private accounts: AccountsService) {}
  current(userId: number) { return this.db.shift.findFirst({ where: { userId, closedAt: null } }); }
  async open(userId: number, floatPiasters: number) {
    if (await this.current(userId)) fail('عندك وردية مفتوحة بالفعل.', 'اقفلها الأول أو كمّل البيع عليها.');
    if (!Number.isInteger(floatPiasters) || floatPiasters < 0) fail('رصيد الدرج غير صحيح.', 'اكتب مبلغ صفر أو أكبر.');
    return this.db.shift.create({ data: { activityId: act(),  userId, floatPiasters } });
  }
  openShifts() { return this.db.shift.findMany({ where: { closedAt: null }, include: { user: { select: { fullName: true } } }, orderBy: { id: 'asc' } }); }
  async close(userId: number, countedPiasters: unknown, blind = false) {
    const s = await this.current(userId);
    if (!s) fail('مفيش وردية مفتوحة.', 'افتح وردية الأول.');
    return this.closeById(s!.id, countedPiasters, blind);
  }
  /** Owner's choice (Settings): may the cashier see what should be in the drawer? Default yes. */
  async cashierSeesDrawer() {
    const r = await this.db.setting.findUnique({ where: { key: 'cashierSeesDrawer' } });
    return (r?.value ?? '1') !== '0';
  }

  /** What happened in one shift and what the drawer should hold now. All amounts in piasters. */
  async summary(shiftId: number) {
    const s = await this.db.shift.findUnique({ where: { id: shiftId } });
    if (!s) fail('الوردية دي مش موجودة.', 'اختار وردية صحيحة.', 404);
    const a = await this.db.sale.aggregate({ where: { shiftId }, _sum: { totalPiasters: true, cashPiasters: true, changePiasters: true, cardPiasters: true, creditPiasters: true }, _count: true });
    // cash refunds paid from this drawer (for sales of this or an earlier shift): old whole-receipt returns and new return documents
    const r = await this.db.sale.aggregate({ where: { returnShiftId: shiftId }, _sum: { refundCashPiasters: true } });
    const r2 = await this.db.saleReturn.aggregate({ where: { shiftId }, _sum: { refundCashPiasters: true } });
    const ex = await this.db.expense.aggregate({ where: { shiftId, fromDrawer: true }, _sum: { amountPiasters: true } });
    const pe = await this.db.partyEntry.aggregate({ where: { shiftId }, _sum: { drawerPiasters: true } });
    const dp = await this.db.purchase.aggregate({ where: { shiftId, paySource: 'DRAWER', status: { not: 'VOID' } }, _sum: { paidPiasters: true } });
    const dm = await this.db.drawerMove.groupBy({ by: ['kind'], where: { shiftId }, _sum: { amountPiasters: true } });
    const drawerIn = dm.find(x => x.kind === 'IN')?._sum.amountPiasters ?? 0, drawerOut = dm.find(x => x.kind === 'OUT')?._sum.amountPiasters ?? 0;
    const cashSales = (a._sum.cashPiasters ?? 0) - (a._sum.changePiasters ?? 0);
    const refundCash = (r._sum.refundCashPiasters ?? 0) + (r2._sum.refundCashPiasters ?? 0);
    const expenses = ex._sum.amountPiasters ?? 0, party = pe._sum.drawerPiasters ?? 0, drawerPurchases = dp._sum.paidPiasters ?? 0;
    return {
      shiftId, openedAt: s!.openedAt, floatPiasters: s!.floatPiasters, salesCount: a._count, salesTotalPiasters: a._sum.totalPiasters ?? 0,
      cashSalesPiasters: cashSales, cardSalesPiasters: a._sum.cardPiasters ?? 0, creditSalesPiasters: a._sum.creditPiasters ?? 0,
      cashRefundsPiasters: refundCash, drawerExpensesPiasters: expenses, customerSupplierCashPiasters: party, drawerPurchasesPiasters: drawerPurchases,
      drawerInPiasters: drawerIn, drawerOutPiasters: drawerOut,
      expectedPiasters: s!.floatPiasters + drawerIn - drawerOut + party - expenses - drawerPurchases + cashSales - refundCash,
    };
  }

  /** Counting is blind for a cashier: the answer says match, short or over, without the day's takings. */
  async closeById(shiftId: number, countedPiasters: unknown, blind = false) {
    const s = await this.db.shift.findUnique({ where: { id: shiftId } });
    if (!s || s.closedAt) fail('الوردية دي مش مفتوحة.', 'اختار وردية مفتوحة.');
    if (typeof countedPiasters !== 'number' || !Number.isInteger(countedPiasters) || countedPiasters < 0 || countedPiasters > 1_000_000_000_00)
      fail('الفلوس المعدودة غير صحيحة.', 'عدّ الدرج واكتب المبلغ بالأرقام (صفر أو أكبر). الوردية لسه مفتوحة.');
    const counted = countedPiasters as number;
    const sm = await this.summary(s!.id);
    const expected = sm.expectedPiasters;
    const closed = await this.db.shift.update({ where: { id: s!.id }, data: { closedAt: new Date(), countedPiasters: counted, expectedPiasters: expected } });
    await this.depositOnClose(s!.id, counted, sm.cardSalesPiasters, s!.userId);
    const diff = counted - expected;
    if (blind && !(await this.cashierSeesDrawer())) return { id: closed.id, closedAt: closed.closedAt, result: diff === 0 ? 'MATCH' : diff > 0 ? 'OVER' : 'SHORT' };
    return { ...closed, summary: sm, differencePiasters: diff, result: diff === 0 ? 'MATCH' : diff > 0 ? 'OVER' : 'SHORT' };
  }

  /**
   * قفل الوردية بيودّع الفلوس: الكاش اللي اتعد في الدرج بيروح الخزنة، وإجمالي الفيزا بيروح البنك.
   * حركتين مربوطين بالوردية، ومش بيتكرروا لو الوردية اتقفلت تاني (أو الإعداد مقفول).
   * القفل مش بيغيّر ربح ولا مصروف: الفلوس بتتنقل بين مكانين بس.
   */
  private async depositOnClose(shiftId: number, cashPiasters: number, cardPiasters: number, userId: number) {
    const on = (await this.db.setting.findUnique({ where: { key: 'shiftCloseDeposits' } }))?.value !== '0';
    if (!on) return;
    const already = await this.db.accountMove.findFirst({ where: { refType: 'SHIFT_CLOSE', refId: shiftId } });
    if (already) return;
    const cash = Math.max(0, cashPiasters), card = Math.max(0, cardPiasters);
    // الخزنة والبنك اللي بيتودع فيهم بيتحددوا مرة في الإعدادات؛ ولو مفيش، أول حساب من النوع ده
    const safeId = await this.closeAccount('shiftCloseSafeId', 'SAFE');
    const bankId = await this.closeAccount('shiftCloseBankId', 'BANK');
    if (cash > 0 && safeId) await this.accounts.deposit(this.db as any, safeId, cash, `إيداع وردية ${shiftId}`, 'SHIFT_CLOSE', shiftId, userId);
    if (card > 0 && bankId) await this.accounts.deposit(this.db as any, bankId, card, `فيزا وردية ${shiftId}`, 'SHIFT_CLOSE', shiftId, userId);
  }

  /** الحساب اللي بيتودع فيه عند القفل: من الإعدادات، ولو مش متحدد أول حساب من النوع ده. */
  private async closeAccount(settingKey: string, type: 'SAFE' | 'BANK'): Promise<number | null> {
    const v = Number((await this.db.setting.findUnique({ where: { key: settingKey } }))?.value ?? '');
    if (Number.isInteger(v) && v > 0) {
      const a = await this.db.moneyAccount.findFirst({ where: { id: v, active: true } });
      if (a) return a.id;
    }
    const first = await this.db.moneyAccount.findFirst({ where: { type, active: true }, orderBy: { id: 'asc' } });
    return first?.id ?? null;
  }

  /** Cash added to or taken out of the open shift's drawer with a reason (not a sale, not an expense). */
  async move(userId: number, kind: unknown, amountPiasters: unknown, reason: unknown) {
    const s = await this.current(userId);
    if (!s) fail('مفيش وردية مفتوحة عندك.', 'افتح وردية الأول وبعدين سجّل الإيداع أو السحب.');
    if (kind !== 'IN' && kind !== 'OUT') fail('نوع الحركة غير صحيح.', 'اختار إيداع أو سحب.');
    if (typeof amountPiasters !== 'number' || !Number.isInteger(amountPiasters) || amountPiasters <= 0 || amountPiasters > 1_000_000_000_00)
      fail('المبلغ غير صحيح.', 'اكتب مبلغ أكبر من صفر بالأرقام.');
    const why = String(reason ?? '').trim();
    if (why.length < 2) fail('السبب مطلوب.', 'اكتب سبب الإيداع أو السحب (مثلاً: فكة من البنك، سلفة، دفع للمورد).');
    if (why.length > 200) fail('السبب طويل.', 'اكتبه في أقل من 200 حرف.');
    if (kind === 'OUT') {
      const sm = await this.summary(s!.id);
      if (amountPiasters > sm.expectedPiasters) fail('المبلغ أكبر من اللي المفروض في الدرج.', `المفروض في الدرج دلوقتي ${(sm.expectedPiasters / 100).toFixed(2)}. اكتب مبلغ أقل أو أودع الأول.`, 409);
    }
    const mv = await this.db.drawerMove.create({ data: { activityId: act(), shiftId: s!.id, userId, kind, amountPiasters, reason: why } });
    await audit(this.db, { userId, action: kind === 'IN' ? 'drawer_in' : 'drawer_out', detail: why, amountPiasters });
    return mv;
  }
  async moves(shiftId: number) { return this.db.drawerMove.findMany({ where: { shiftId }, orderBy: { id: 'asc' } }); }
}
