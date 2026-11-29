import { Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { fail } from '../common/errors';

@Injectable()
export class ShiftsService {
  constructor(private db: PrismaService) {}
  current(userId: number) { return this.db.shift.findFirst({ where: { userId, closedAt: null } }); }
  async open(userId: number, floatPiasters: number) {
    if (await this.current(userId)) fail('عندك وردية مفتوحة بالفعل.', 'اقفلها الأول أو كمّل البيع عليها.');
    if (!Number.isInteger(floatPiasters) || floatPiasters < 0) fail('رصيد الدرج غير صحيح.', 'اكتب مبلغ صفر أو أكبر.');
    return this.db.shift.create({ data: { userId, floatPiasters } });
  }
  openShifts() { return this.db.shift.findMany({ where: { closedAt: null }, include: { user: { select: { fullName: true } } }, orderBy: { id: 'asc' } }); }
  async close(userId: number, countedPiasters: unknown, role = 'OWNER') {
    const s = await this.current(userId);
    if (!s) fail('مفيش وردية مفتوحة.', 'افتح وردية الأول.');
    return this.closeById(s!.id, countedPiasters, role);
  }
  /** Counting is blind for a cashier: the answer says match, short or over, without the day's takings. */
  async closeById(shiftId: number, countedPiasters: unknown, role = 'OWNER') {
    const s = await this.db.shift.findUnique({ where: { id: shiftId } });
    if (!s || s.closedAt) fail('الوردية دي مش مفتوحة.', 'اختار وردية مفتوحة.');
    if (typeof countedPiasters !== 'number' || !Number.isInteger(countedPiasters) || countedPiasters < 0 || countedPiasters > 1_000_000_000_00)
      fail('الفلوس المعدودة غير صحيحة.', 'عدّ الدرج واكتب المبلغ بالأرقام (صفر أو أكبر). الوردية لسه مفتوحة.');
    const counted = countedPiasters as number;
    const a = await this.db.sale.aggregate({ where: { shiftId: s!.id }, _sum: { cashPiasters: true, changePiasters: true } });
    // cash refunds paid from this drawer (for sales of this or an earlier shift): old whole-receipt returns and new return documents
    const r = await this.db.sale.aggregate({ where: { returnShiftId: s!.id }, _sum: { refundCashPiasters: true } });
    const r2 = await this.db.saleReturn.aggregate({ where: { shiftId: s!.id }, _sum: { refundCashPiasters: true } });
    const ex = await this.db.expense.aggregate({ where: { shiftId: s!.id, fromDrawer: true }, _sum: { amountPiasters: true } });
    const pe = await this.db.partyEntry.aggregate({ where: { shiftId: s!.id }, _sum: { drawerPiasters: true } });
    const expected = s!.floatPiasters + (pe._sum.drawerPiasters ?? 0) - (ex._sum.amountPiasters ?? 0) + (a._sum.cashPiasters ?? 0) - (a._sum.changePiasters ?? 0) - (r._sum.refundCashPiasters ?? 0) - (r2._sum.refundCashPiasters ?? 0);
    const closed = await this.db.shift.update({ where: { id: s!.id }, data: { closedAt: new Date(), countedPiasters: counted, expectedPiasters: expected } });
    const diff = counted - expected;
    if (role === 'CASHIER') return { id: closed.id, closedAt: closed.closedAt, result: diff === 0 ? 'MATCH' : diff > 0 ? 'OVER' : 'SHORT' };
    return { ...closed, differencePiasters: diff, result: diff === 0 ? 'MATCH' : diff > 0 ? 'OVER' : 'SHORT' };
  }
}
