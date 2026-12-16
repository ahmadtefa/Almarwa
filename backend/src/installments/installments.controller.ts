import { Body, Controller, Get, Param, ParseIntPipe, Post, Query, Req } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { activityId as act } from '../common/activity-context';
import { Need, NeedAny } from '../auth/guard';
import { fail } from '../common/errors';

const DAY = 24 * 60 * 60 * 1000;

/** Adds months with the day clamped to the month's last day, so 31 January + 1 month is 28/29 February, not 3 March. */
export function addMonths(from: Date, n: number): Date {
  const d = new Date(from.getTime());
  const day = d.getDate();
  d.setDate(1);
  d.setMonth(d.getMonth() + n);
  const last = new Date(d.getFullYear(), d.getMonth() + 1, 0).getDate();
  d.setDate(Math.min(day, last));
  return d;
}

/** The date instalment n (0 = the first) falls due: a month apart, or half a month (15 days) apart. */
export function dueDate(first: Date, every: string, n: number): Date {
  return every === 'HALF_MONTH' ? new Date(first.getTime() + n * 15 * DAY) : addMonths(first, n);
}

/** Splits an amount over n instalments; the last one takes the piasters the division left over. */
export function schedule(totalPiasters: number, count: number, firstDueAt: Date, every: string) {
  const base = Math.floor(totalPiasters / count);
  const rows: { seq: number; dueAt: Date; amountPiasters: number }[] = [];
  let left = totalPiasters;
  for (let i = 0; i < count; i++) {
    const amount = i === count - 1 ? left : base;
    left -= amount;
    rows.push({ seq: i + 1, dueAt: dueDate(firstDueAt, every, i), amountPiasters: amount });
  }
  return rows;
}

/** Instalments a customer still owes, what is next and what is late. */
@Controller('installments')
export class InstallmentsController {
  constructor(private db: PrismaService) {}

  /** Every customer with a plan: what is left, the next instalment and how many are late. */
  @NeedAny('sell', 'reports') @Get('customers') async customers() {
    const plans = await this.db.installmentPlan.findMany({
      include: { party: { select: { id: true, name: true, phone: true } }, installments: { orderBy: { seq: 'asc' } } },
      orderBy: { createdAt: 'desc' },
    });
    const now = Date.now();
    const byParty = new Map<number, any>();
    for (const p of plans) {
      const open = p.installments.filter(i => i.paidAt == null);
      if (!open.length) continue;
      const late = open.filter(i => i.dueAt.getTime() < now);
      const row = byParty.get(p.partyId) ?? { partyId: p.partyId, name: p.party.name, phone: p.party.phone,
        remainingPiasters: 0, lateCount: 0, latePiasters: 0, nextDueAt: null as Date | null, nextPiasters: 0, plans: 0 };
      row.remainingPiasters += open.reduce((a, i) => a + i.amountPiasters, 0);
      row.lateCount += late.length;
      row.latePiasters += late.reduce((a, i) => a + i.amountPiasters, 0);
      const next = open[0];
      if (next && (row.nextDueAt == null || next.dueAt < row.nextDueAt)) { row.nextDueAt = next.dueAt; row.nextPiasters = next.amountPiasters; }
      row.plans += 1;
      byParty.set(p.partyId, row);
    }
    const rows = [...byParty.values()].sort((a, b) => (a.nextDueAt?.getTime() ?? 0) - (b.nextDueAt?.getTime() ?? 0));
    return { rows, lateCount: rows.reduce((a, r) => a + r.lateCount, 0), latePiasters: rows.reduce((a, r) => a + r.latePiasters, 0) };
  }

  /** The instalments that are late right now: customer, amount, and how many days. */
  @NeedAny('sell', 'reports') @Get('overdue') async overdue() {
    const now = new Date();
    const rows = await this.db.installment.findMany({ where: { paidAt: null, dueAt: { lt: now } }, orderBy: { dueAt: 'asc' }, take: 200,
      include: { plan: { include: { party: { select: { id: true, name: true, phone: true } }, sale: { select: { number: true } } } } } });
    return rows.map(i => ({ id: i.id, dueAt: i.dueAt, amountPiasters: i.amountPiasters,
      partyId: i.plan.partyId, partyName: i.plan.party.name, phone: i.plan.party.phone, saleNumber: i.plan.sale.number,
      daysLate: Math.max(0, Math.floor((now.getTime() - i.dueAt.getTime()) / DAY)) }));
  }

  /** One customer's plans and instalments, with what is next. */
  @NeedAny('sell', 'reports') @Get() async ofCustomer(@Query('partyId') partyId?: string) {
    const id = Number(partyId);
    if (!Number.isInteger(id) || id <= 0) fail('العميل مطلوب.', 'اختار العميل الأول.');
    const plans = await this.db.installmentPlan.findMany({ where: { partyId: id }, orderBy: { createdAt: 'desc' },
      include: { installments: { orderBy: { seq: 'asc' } }, sale: { select: { number: true, at: true, totalPiasters: true } } } });
    const now = Date.now();
    return plans.map(p => ({ id: p.id, saleId: p.saleId, saleNumber: p.sale.number, at: p.sale.at, totalPiasters: p.totalPiasters,
      downPiasters: p.downPiasters, count: p.count, every: p.every, firstDueAt: p.firstDueAt,
      paidPiasters: p.installments.filter(i => i.paidAt != null).reduce((a, i) => a + i.amountPiasters, 0),
      remainingPiasters: p.installments.filter(i => i.paidAt == null).reduce((a, i) => a + i.amountPiasters, 0),
      lateCount: p.installments.filter(i => i.paidAt == null && i.dueAt.getTime() < now).length,
      installments: p.installments.map(i => ({ id: i.id, seq: i.seq, dueAt: i.dueAt, amountPiasters: i.amountPiasters,
        paidAt: i.paidAt, late: i.paidAt == null && i.dueAt.getTime() < now })) }));
  }

  /** Collecting one instalment: a normal customer payment (cash or bank card), and the instalment is marked paid. */
  @NeedAny('sell', 'reports') @Post(':id/pay') async pay(@Param('id', ParseIntPipe) id: number, @Body() b: { method?: string; fromDrawer?: boolean; note?: string }, @Req() r: any) {
    const i = await this.db.installment.findUnique({ where: { id }, include: { plan: { include: { party: true } } } });
    if (!i) fail('القسط ده مش موجود.', 'حدّث الشاشة.', 404);
    if (i!.paidAt) fail('القسط ده متسدد قبل كده.', 'حدّث الشاشة.', 409);
    const method = b?.method === 'CARD' ? 'CARD' : 'CASH';
    let shiftId: number | null = null, drawer = 0;
    if (method === 'CASH' && b?.fromDrawer) {
      const s = await this.db.shift.findFirst({ where: { userId: r.user.sub, closedAt: null } });
      if (!s) fail('مفيش وردية مفتوحة عشان الدرج.', 'افتح وردية الأول، أو سجّل الدفعة «كارت».');
      shiftId = s!.id; drawer = i!.amountPiasters;
    }
    return this.db.$transaction(async tx => {
      const entry = await tx.partyEntry.create({ data: { activityId: act(), partyId: i!.plan.partyId, at: new Date(), kind: 'PAYMENT',
        amountPiasters: i!.amountPiasters, method, note: (b?.note ?? '').trim().slice(0, 200) || `قسط ${i!.seq}`,
        drawerPiasters: drawer, shiftId, userId: r.user.sub } });
      const done = await tx.installment.update({ where: { id }, data: { paidAt: new Date(), entryId: entry.id } });
      return { installment: done, entry };
    });
  }
}
