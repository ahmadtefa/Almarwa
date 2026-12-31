import { Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { fail } from '../common/errors';
import { businessDate, businessDayWindow } from '../kayan/kayan-map';

export const pad8 = (n: number) => String(n).padStart(8, '0');
export const invoiceNote = (n: number) => `فاتورة شراء ${pad8(n)}`;
// a line that cancels another line: the statement keeps both, and the cancelled one is marked «اتعكست»
export const REVERSALS = new Set(['PAYMENT_REVERSAL', 'PURCHASE_REVERSAL', 'OPENING_REVERSAL', 'SUPPLIER_REFUND_REVERSAL']);
export const REVERSIBLE = new Set(['PAYMENT', 'PURCHASE', 'OPENING', 'SUPPLIER_REFUND']);
/** One line of a statement: what it was, what it moved, and (filled in per period) the balance after it. */
export interface Move {
  at: Date; source: 'ENTRY' | 'INVOICE' | 'RETURN'; kind: string; refId: number; label: string; note: string | null;
  debitPiasters: number; creditPiasters: number; reversed: boolean; entryId?: number;
}
export const SOURCE_RANK: Record<Move['source'], number> = { ENTRY: 0, INVOICE: 1, RETURN: 2 };
// which way each kind moves the account: +1 raises what the party owes us (a customer) or we owe him (a supplier), -1 lowers it
export const ENTRY_SIGN_CUSTOMER: Record<string, number> = { OPENING: 1, OPENING_REVERSAL: -1, PAYMENT: -1, PAYMENT_REVERSAL: 1 };
export const ENTRY_SIGN_SUPPLIER: Record<string, number> = { PURCHASE: 1, PURCHASE_REVERSAL: -1, PAYMENT: -1, PAYMENT_REVERSAL: 1,
  SUPPLIER_REFUND: -1, SUPPLIER_REFUND_REVERSAL: 1 };
export const ENTRY_LABEL: Record<string, string> = { PAYMENT: 'دفعة', PAYMENT_REVERSAL: 'عكس دفعة', OPENING: 'رصيد افتتاحي',
  OPENING_REVERSAL: 'عكس رصيد افتتاحي', PURCHASE: 'بضاعة اتسلمت (آجل)', PURCHASE_REVERSAL: 'عكس بضاعة',
  SUPPLIER_REFUND: 'مبلغ مسترد من المورّد', SUPPLIER_REFUND_REVERSAL: 'عكس مبلغ مسترد' };

/**
 * رصيد العميل/المورّد من مكان واحد: كشف الحساب القديم زي ما هو، ونفس الكود بيرجّع «المتبقي»
 * اللي شاشة العميل بتقراه واللي حد الائتمان بيتقاس بيه — فمستحيل يبقى عندنا رقمين مختلفين.
 */
@Injectable()
export class PartyBalanceService {
  constructor(private db: PrismaService) {}

  private dayStart(raw: string): Date {
    const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec((raw ?? '').trim());
    if (!m) fail('التاريخ غير صحيح.', 'اكتب التاريخ بالشكل 2026-12-31، أو اختاره من التقويم.');
    const y = Number(m![1]), mo = Number(m![2]), d = Number(m![3]);
    const dt = new Date(y, mo - 1, d);
    if (dt.getFullYear() !== y || dt.getMonth() !== mo - 1 || dt.getDate() !== d)
      fail('التاريخ غير صحيح.', 'الشهر من 1 لـ 12، واليوم لازم يكون موجود في الشهر ده.');
    return dt;
  }
  private nextDay(dt: Date): Date { return new Date(dt.getFullYear(), dt.getMonth(), dt.getDate() + 1); }

  async statement(id: number, from?: string, to?: string) {
    const p = await this.db.party.findUnique({ where: { id } });
    if (!p) fail('الحساب ده مش موجود.', 'حدّث القايمة.', 404);
    const raw = await this.db.partyEntry.findMany({ where: { partyId: id }, orderBy: [{ at: 'desc' }, { id: 'desc' }] });
    const reversed = new Set(raw.filter(e => REVERSALS.has(e.kind) && e.reversesId !== null).map(e => e.reversesId as number));
    // a supplier's invoices tell which «بضاعة» lines came from a purchase invoice and which the cashier typed by hand
    const all = p!.kind === 'SUPPLIER'
      ? await this.db.purchase.findMany({ where: { supplierId: id },
          select: { id: true, number: true, at: true, status: true, totalPiasters: true, paidPiasters: true, creditPiasters: true,
            returns: { select: { id: true, number: true, at: true, refundTotalPiasters: true } } } })
      : [];
    const invoiceNotes = new Set(all.map(x => invoiceNote(x.number)));
    const entries = raw.map(e => ({ ...e, reversed: REVERSIBLE.has(e.kind) && reversed.has(e.id),
      manual: e.kind === 'PURCHASE' && !invoiceNotes.has(e.note ?? '') }));
    const sum = (k: string) => entries.filter(e => e.kind === k).reduce((a, e) => a + e.amountPiasters, 0);
    const supplier = p!.kind === 'SUPPLIER';
    // خطة التقسيط بتيجي مع الفاتورة نفسها: الكشف والشاشة والورق بيقروا من مكان واحد
    const sales = supplier ? [] : await this.db.sale.findMany({ where: { partyId: id, status: { not: 'VOID' } },
      include: { returns: true, installmentPlan: { include: { installments: { orderBy: { seq: 'asc' } } } } },
      orderBy: { number: 'desc' } });
    const money = (v: number) => (v / 100).toFixed(2);

    // ---- the lines: what raised the balance (debit) and what lowered it (credit) ----
    // A refund from the supplier is the one line whose direction is not fixed by its kind: money coming back
    // un-pays what we already paid (the balance rises back), and only the part above everything we ever paid is
    // money of his left with us (the balance drops below zero). The split follows the owner's rule exactly, so the
    // last figure of the statement is the same number the screen calls «المتبقي».
    const paidAtInvoiceAll = all.filter(x => x.status !== 'VOID').reduce((a, x) => a + x.paidPiasters, 0);
    const paidBeforeRefunds = paidAtInvoiceAll + sum('PAYMENT') - sum('PAYMENT_REVERSAL');
    const refundsNet = sum('SUPPLIER_REFUND') - sum('SUPPLIER_REFUND_REVERSAL');
    let refundToUnpay = Math.max(0, Math.min(paidBeforeRefunds, refundsNet));
    const moves: Move[] = [];
    for (const e of [...entries].sort((a, b) => a.at.getTime() - b.at.getTime() || a.id - b.id)) {
      if (supplier && e.kind === 'SUPPLIER_REFUND' && !e.reversed) {
        const unpay = Math.min(e.amountPiasters, Math.max(0, refundToUnpay));
        refundToUnpay -= unpay;
        if (unpay > 0) moves.push({ at: e.at, source: 'ENTRY', kind: 'SUPPLIER_REFUND_UNPAY', refId: e.id, label: 'مبلغ رجع من المورّد (بيلغي اللي دفعناه)',
          note: e.note ?? null, debitPiasters: unpay, creditPiasters: 0, reversed: false, entryId: e.id });
        if (e.amountPiasters - unpay > 0) moves.push({ at: e.at, source: 'ENTRY', kind: 'SUPPLIER_REFUND', refId: e.id, label: 'مبلغ رجع من المورّد زيادة (رصيد لينا)',
          note: e.note ?? null, debitPiasters: 0, creditPiasters: e.amountPiasters - unpay, reversed: false, entryId: e.id });
        continue;
      }
      const sign = (supplier ? ENTRY_SIGN_SUPPLIER : ENTRY_SIGN_CUSTOMER)[e.kind];
      if (sign === undefined) continue; // a kind that does not move this side's balance
      if (e.kind === 'PURCHASE' && !e.manual) continue; // its own invoice line carries it
      moves.push({ at: e.at, source: 'ENTRY', kind: e.kind, refId: e.id, label: ENTRY_LABEL[e.kind] ?? e.kind, note: e.note ?? null,
        debitPiasters: sign > 0 ? e.amountPiasters : 0, creditPiasters: sign > 0 ? 0 : e.amountPiasters,
        reversed: e.reversed, entryId: e.id });
    }
    if (supplier) {
      for (const inv of all) {
        if (inv.status === 'VOID') continue;
        const onAccount = inv.totalPiasters - inv.paidPiasters;
        if (onAccount !== 0) moves.push({ at: inv.at, source: 'INVOICE', kind: 'PURCHASE_INVOICE', refId: inv.id, label: 'فاتورة شراء (آجل)',
          note: `فاتورة شراء ${pad8(inv.number)} من إجمالي ${money(inv.totalPiasters)}، مدفوع عند الاستلام ${money(inv.paidPiasters)}`,
          debitPiasters: onAccount, creditPiasters: 0, reversed: false });
        for (const r of inv.returns) if (r.refundTotalPiasters !== 0)
          moves.push({ at: r.at, source: 'RETURN', kind: 'PURCHASE_RETURN', refId: r.id, label: 'مرتجع شراء',
            note: `مرتجع شراء ${pad8(r.number)} على فاتورة ${pad8(inv.number)}`, debitPiasters: 0, creditPiasters: r.refundTotalPiasters, reversed: false });
      }
    } else {
      for (const s of sales) {
        if (s.creditPiasters !== 0) moves.push({ at: s.at, source: 'INVOICE', kind: 'SALE_CREDIT', refId: s.id, label: 'فاتورة آجلة',
          note: `فاتورة ${pad8(s.number)} من إجمالي ${money(s.totalPiasters)}، آجل ${money(s.creditPiasters)}`,
          debitPiasters: s.creditPiasters, creditPiasters: 0, reversed: false });
        for (const r of s.returns) if (r.creditOffsetPiasters !== 0)
          moves.push({ at: r.at, source: 'RETURN', kind: 'SALE_RETURN', refId: r.id, label: 'مرتجع',
            note: `مرتجع ${pad8(r.number)} على فاتورة ${pad8(s.number)}`, debitPiasters: 0, creditPiasters: r.creditOffsetPiasters, reversed: false });
      }
    }
    // oldest first: the statement is read forward. Same moment: the entry, then the invoice, then the return.
    moves.sort((a, b) => a.at.getTime() - b.at.getTime() || SOURCE_RANK[a.source] - SOURCE_RANK[b.source] || a.refId - b.refId);

    const start = from ? this.dayStart(from) : null;
    const end = to ? this.nextDay(this.dayStart(to)) : null;
    if (start && end && start.getTime() >= end.getTime())
      fail('المدة غير صحيحة.', 'خلي «من تاريخ» قبل «إلى تاريخ»، أو نفس اليوم في الخانتين.');
    const opening = start ? moves.filter(m => m.at.getTime() < start.getTime()).reduce((a, m) => a + m.debitPiasters - m.creditPiasters, 0) : 0;
    let running = opening, periodDebit = 0, periodCredit = 0;
    const ledger = moves
      .filter(m => (!start || m.at.getTime() >= start.getTime()) && (!end || m.at.getTime() < end.getTime()))
      .map(m => {
        running += m.debitPiasters - m.creditPiasters;
        periodDebit += m.debitPiasters; periodCredit += m.creditPiasters;
        return { ...m, at: m.at.toISOString(), balancePiasters: running };
      });
    const remainingPiasters = moves.reduce((a, m) => a + m.debitPiasters - m.creditPiasters, 0);
    const statement = { ledger, openingBalancePiasters: opening, closingBalancePiasters: running,
      periodDebitPiasters: periodDebit, periodCreditPiasters: periodCredit, from: from ?? null, to: to ?? null,
      remainingPiasters };

    if (supplier) {
      // What we bought is the supplier's whole invoice, not only the part that stayed unpaid: an invoice of 10,000
      // paid 6,000 at the door used to show up here as 4,000. An invoice posts a ledger entry for the unpaid part
      // only, so the invoice value is that entry plus what was paid at the door; a balance the owner types in by
      // hand has no invoice behind it and lives in the ledger alone. Paid = what went at the invoice + later
      // payments, and remaining stays the ledger (bought - paid = remaining still holds).
      const invoices = all.filter(x => x.status !== 'VOID');
      const paidAtInvoice = paidAtInvoiceAll;
      const returned = invoices.reduce((a, x) => a + x.returns.reduce((y, r) => y + r.refundTotalPiasters, 0), 0);
      // goods handed over on account that were typed by hand stay a «بضاعة» line until one is reversed; a reversed
      // line stays on the statement but no longer counts as bought
      const manual = entries.filter(e => e.manual).reduce((a, e) => a + e.amountPiasters, 0) - sum('PURCHASE_REVERSAL');
      const bought = invoices.reduce((a, x) => a + x.totalPiasters, 0) - returned + manual;
      // the owner's rule: money back from the supplier settles what we paid first, and only what is left over after
      // the paid is fully settled becomes a balance in our favour. A return of 11,400 against 6,000 paid and 6,000
      // refunded leaves zero, never minus 12,000; a refund of 700 against 400 owed leaves 300 for us.
      const paidCash = paidAtInvoice + sum('PAYMENT') - sum('PAYMENT_REVERSAL');
      const refund = sum('SUPPLIER_REFUND') - sum('SUPPLIER_REFUND_REVERSAL');
      const paidEffective = Math.max(0, paidCash - refund), excess = Math.max(0, refund - paidCash);
      return { party: p, entries, boughtPiasters: bought, paidPiasters: paidEffective, refundExcessPiasters: excess,
        sales: [] as any[], ...statement };
    }
    const bought = sales.reduce((a, s) => a + s.totalPiasters, 0);
    const returned = sales.reduce((a, s) => a + s.returns.reduce((x, r) => x + r.refundTotalPiasters, 0), 0);
    // a balance carried over from the shop's old books (a customer who already owed money before he moved to the
    // program): typed once by the owner with its reason, and it raises what he owes exactly like an unpaid invoice
    const openingBalance = sum('OPENING') - sum('OPENING_REVERSAL');
    // ---- الفواتير: كل فاتورة بسطرها، مدفوعة كانت ولا آجلة ----
    // الفاتورة الكاش مش على الحساب، فمكانها هنا مش في دفتر الحركات: عميل دفع كاش لازم يلاقي فاتورته
    // في كشفه برضه. المدفوع والباقي بيتحسبوا بنفس قاعدة الورق من زمان، مش بحساب تاني.
    const todayStart = businessDayWindow(businessDate(new Date())).start;
    const stateOf = (i: { paidAt: Date | null; dueAt: Date }) => i.paidAt != null ? 'PAID' : (i.dueAt.getTime() < todayStart.getTime() ? 'LATE' : 'DUE');
    const invoices = sales.map(s => {
      const plan = s.installmentPlan;
      const rows = plan ? plan.installments.map(i => ({ seq: i.seq, dueAt: i.dueAt, amountPiasters: i.amountPiasters, paidAt: i.paidAt, status: stateOf(i) })) : [];
      const open = rows.filter(r => r.paidAt == null);
      return {
        number: s.number, at: s.at, totalPiasters: s.totalPiasters,
        // المدفوع عند الفاتورة = إجماليها ناقص اللي اتحول على الحساب
        paidPiasters: s.totalPiasters - s.creditPiasters,
        // الباقي من الفاتورة: الآجل بعد ما المرتجع اللي اتخصم منها شاله
        remainingPiasters: s.creditPiasters - s.returns.reduce((a, r) => a + r.creditOffsetPiasters, 0),
        returnedPiasters: s.returns.reduce((a, r) => a + r.refundTotalPiasters, 0),
        plan: plan ? {
          count: plan.count, every: plan.every, downPiasters: plan.downPiasters, totalPiasters: plan.totalPiasters,
          paidPiasters: rows.filter(r => r.paidAt != null).reduce((a, r) => a + r.amountPiasters, 0),
          remainingPiasters: open.reduce((a, r) => a + r.amountPiasters, 0),
          nextDueAt: open.length ? open[0].dueAt : null,
          nextPiasters: open.length ? open[0].amountPiasters : 0,
          lateCount: rows.filter(r => r.status === 'LATE').length,
          installments: rows,
        } : null,
      };
    });
    // أقرب قسط جاي على الحساب كله والمتأخرات: اللي بيتكتب فوق الكشف
    const openRows = invoices.flatMap(inv => (inv.plan?.installments ?? []).filter(r => r.paidAt == null).map(r => ({ ...r, saleNumber: inv.number })));
    const next = openRows.slice().sort((a, b) => a.dueAt.getTime() - b.dueAt.getTime() || a.saleNumber - b.saleNumber)[0] ?? null;
    const lateRows = openRows.filter(r => r.status === 'LATE');
    return { party: p, entries, boughtPiasters: bought - returned, paidPiasters: bought - returned + openingBalance - remainingPiasters,
      sales: sales.map(s => ({ number: s.number, at: s.at, totalPiasters: s.totalPiasters, creditPiasters: s.creditPiasters })),
      invoices,
      nextDueAt: next?.dueAt ?? null, nextPiasters: next?.amountPiasters ?? 0, nextSaleNumber: next?.saleNumber ?? null,
      lateCount: lateRows.length, latePiasters: lateRows.reduce((a, r) => a + r.amountPiasters, 0),
      ...statement };
  }

  /** المتبقي على الطرف: نفس رقم «المتبقي» في كشف الحساب بالحرف. */
  async remaining(id: number): Promise<number> { return (await this.statement(id)).remainingPiasters; }
}
