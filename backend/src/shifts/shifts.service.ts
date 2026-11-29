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
  async close(userId: number, countedPiasters: number) {
    const s = await this.current(userId);
    if (!s) fail('مفيش وردية مفتوحة.', 'افتح وردية الأول.');
    const a = await this.db.sale.aggregate({ where: { shiftId: s!.id }, _sum: { cashPiasters: true, changePiasters: true } });
    const expected = s!.floatPiasters + (a._sum.cashPiasters ?? 0) - (a._sum.changePiasters ?? 0);
    const closed = await this.db.shift.update({ where: { id: s!.id }, data: { closedAt: new Date(), countedPiasters, expectedPiasters: expected } });
    return { ...closed, differencePiasters: countedPiasters - expected };
  }
}
