import { Body, Controller, Get, Param, ParseIntPipe, Patch, Post, Query, Req } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { activityId as act } from '../common/activity-context';
import { Need, NeedAny } from '../auth/guard';
import { normalisePhone } from '../common/phone';
import { fail } from '../common/errors';
import { digitsLatin, idsByNameKey } from '../common/search';
import { audit } from '../common/audit';
// «النهارده» بيوم القاهرة: قسط مستحق النهارده «مستحق» مش «متأخر»، ولو السيرفر ساعته على توقيت تاني
import { businessDate, businessDayWindow } from '../kayan/kayan-map';

const fmtDate = (d: Date) => d.toISOString().slice(0, 10);
// a line that cancels another line: the statement keeps both, and the cancelled one is marked «اتعكست»
const REVERSALS = new Set(['PAYMENT_REVERSAL', 'PURCHASE_REVERSAL', 'OPENING_REVERSAL', 'SUPPLIER_REFUND_REVERSAL']);
const REVERSIBLE = new Set(['PAYMENT', 'PURCHASE', 'OPENING', 'SUPPLIER_REFUND']);
// the cancelling line each reversible kind writes: its own kind, the Arabic label, and the log action
const REVERSE_OF: Record<string, [string, string, string]> = {
  PAYMENT: ['PAYMENT_REVERSAL', 'عكس دفعة', 'party_payment_reverse'],
  PURCHASE: ['PURCHASE_REVERSAL', 'عكس بضاعة', 'party_purchase_reverse'],
  OPENING: ['OPENING_REVERSAL', 'عكس رصيد افتتاحي', 'party_opening_reverse'],
  SUPPLIER_REFUND: ['SUPPLIER_REFUND_REVERSAL', 'عكس مبلغ مسترد', 'party_supplier_refund_reverse'],
};
// the note every purchase invoice writes on the «بضاعة» line it creates (same shape as purchases.service)
const pad8 = (n: number) => String(n).padStart(8, '0');
const invoiceNote = (n: number) => `فاتورة شراء ${pad8(n)}`;
import { LoyaltyService } from '../loyalty/loyalty.service';

/** One line of a statement: what it was, what it moved, and (filled in per period) the balance after it. */
interface Move {
  at: Date; source: 'ENTRY' | 'INVOICE' | 'RETURN'; kind: string; refId: number; label: string; note: string | null;
  debitPiasters: number; creditPiasters: number; reversed: boolean; entryId?: number;
}
const SOURCE_RANK: Record<Move['source'], number> = { ENTRY: 0, INVOICE: 1, RETURN: 2 };
// which way each kind moves the account: +1 raises what the party owes us (a customer) or we owe him (a supplier), -1 lowers it
const ENTRY_SIGN_CUSTOMER: Record<string, number> = { OPENING: 1, OPENING_REVERSAL: -1, PAYMENT: -1, PAYMENT_REVERSAL: 1 };
const ENTRY_SIGN_SUPPLIER: Record<string, number> = { PURCHASE: 1, PURCHASE_REVERSAL: -1, PAYMENT: -1, PAYMENT_REVERSAL: 1,
  SUPPLIER_REFUND: -1, SUPPLIER_REFUND_REVERSAL: 1 };
const ENTRY_LABEL: Record<string, string> = { PAYMENT: 'دفعة', PAYMENT_REVERSAL: 'عكس دفعة', OPENING: 'رصيد افتتاحي',
  OPENING_REVERSAL: 'عكس رصيد افتتاحي', PURCHASE: 'بضاعة اتسلمت (آجل)', PURCHASE_REVERSAL: 'عكس بضاعة',
  SUPPLIER_REFUND: 'مبلغ مسترد من المورّد', SUPPLIER_REFUND_REVERSAL: 'عكس مبلغ مسترد' };

/** Optional customer / supplier accounts. A plain cash sale never needs one. */
@Controller('parties')
export class PartiesController {
  constructor(private db: PrismaService, private loyalty: LoyaltyService) {}

  /**
   * Everyone who sells can pick a customer; the reports screens list both kinds. Only names come back.
   * sort=value orders the list by what was really bought, which is the order the owner wants to see.
   * A customer: his invoices minus what he brought back. A supplier: our purchase invoices minus purchase returns.
   * Returns are subtracted here, not dropped: an invoice that came back in part still counts for the part that stayed,
   * and a fully returned one counts zero. Before this, any invoice with a return left the total completely, so a
   * customer who bought 5,000 and returned 500 showed 0 and dropped to the bottom of the list.
   */
  @NeedAny('sell', 'reports') @Get() async list(@Query('kind') kind?: string, @Query('sort') sort?: string, @Query('q') q?: string, @Req() r?: any) {
    const nameIds = q ? await idsByNameKey(this.db, 'Party', q) : [];
    const rows = await this.db.party.findMany({ where: { active: true, ...(kind ? { kind } : {}),
      ...(q ? { OR: [{ id: { in: nameIds } }, { phone: { contains: digitsLatin(q) } }] } : {}) },
      select: { id: true, name: true, phone: true, kind: true, discountPct: true, code: true, address: true }, orderBy: { name: 'asc' } });
    const soldRows = await this.db.sale.findMany({ where: { partyId: { not: null }, status: { not: 'VOID' } },
      select: { partyId: true, totalPiasters: true, returns: { select: { refundTotalPiasters: true } } } });
    const boughtRows = await this.db.purchase.findMany({ where: { supplierId: { not: null }, status: { not: 'VOID' } },
      select: { supplierId: true, totalPiasters: true, returns: { select: { refundTotalPiasters: true } } } });
    const byId = new Map<number, number>();
    const add = (id: number, net: number) => byId.set(id, (byId.get(id) ?? 0) + net);
    for (const s of soldRows) add(s.partyId!, s.totalPiasters - s.returns.reduce((a, r) => a + r.refundTotalPiasters, 0));
    for (const p of boughtRows) add(p.supplierId!, p.totalPiasters - p.returns.reduce((a, r) => a + r.refundTotalPiasters, 0));
    // goods typed by hand on a supplier's account («بضاعة اتسلمت») are not an invoice, so they are added here, and a
    // reversed one comes back off; the invoice's own share is taken out so it is never counted twice
    const typedBy = new Map<number, number>();
    for (const e of await this.db.partyEntry.groupBy({ by: ['partyId', 'kind'], where: { kind: { in: ['PURCHASE', 'PURCHASE_REVERSAL'] } }, _sum: { amountPiasters: true } }))
      typedBy.set(e.partyId, (typedBy.get(e.partyId) ?? 0) + (e.kind === 'PURCHASE' ? 1 : -1) * (e._sum.amountPiasters ?? 0));
    const creditBy = new Map<number, number>();
    for (const p of await this.db.purchase.findMany({ where: { supplierId: { not: null } }, select: { supplierId: true, creditPiasters: true } }))
      creditBy.set(p.supplierId!, (creditBy.get(p.supplierId!) ?? 0) + p.creditPiasters);
    for (const [id, typed] of typedBy) {
      const manual = typed - (creditBy.get(id) ?? 0);
      if (manual !== 0) add(id, manual);
    }
    // the standing discount is an owner setting: the till learns it from the phone lookup, the cashier's list stays names-only
    const staff = r?.user?.perms?.includes('reports') === true;
    const out = rows.map(r => ({ ...(staff ? r : { id: r.id, name: r.name, phone: r.phone, kind: r.kind }), purchasesPiasters: byId.get(r.id) ?? 0 }));
    if (sort === 'value') out.sort((a, b) => b.purchasesPiasters - a.purchasesPiasters || a.name.localeCompare(b.name));
    return out;
  }

  /** Zeroing a customer's loyalty count: a dated marker only. His sales and his balance stay exactly as they are. */
  @Need('reports') @Post(':id/reset-loyalty') async resetLoyalty(@Param('id', ParseIntPipe) id: number, @Body() b: any, @Req() r: any) {
    const p = await this.db.party.findUnique({ where: { id } });
    if (!p) fail('الحساب ده مش موجود.', 'حدّث القايمة.', 404);
    if (p!.kind !== 'CUSTOMER') fail('ده مورد مش عميل.', 'التصفير للعملاء بس.');
    if (!p!.phone) fail('مفيش رقم تليفون مسجل للعميل ده.', 'عدّل العميل واكتب رقم تليفونه الأول، لأن التجميع بيتحسب بالرقم.');
    return this.loyalty.reset(p!.phone, r.user.sub, b?.note);
  }

  /**
   * كود العميل اللي على ورق دفاتره القديمة، وعنوانه: الاتنين اختياريين، وبيتخزنوا بنفس الشكل دايمًا.
   * الفاضي بيتخزن null عشان كشف الحساب يطبع شرطة بدل خانة فاضية.
   */
  private codeOf(b: any): string | null {
    const v = `${b?.code ?? ''}`.trim();
    if (v.length > 30) fail('كود العميل طويل.', 'اكتب الكود في 30 حرف أو أقل، أو سيبه فاضي.');
    return v || null;
  }
  private addressOf(b: any): string | null {
    const v = `${b?.address ?? ''}`.trim();
    if (v.length > 200) fail('عنوان العميل طويل.', 'اكتب العنوان في 200 حرف أو أقل، أو سيبه فاضي.');
    return v || null;
  }

  /** A customer discount is a whole percent from 0 to 100; suppliers never have one. */
  private discountPctOf(b: any, kind: string): number {
    if (kind === 'SUPPLIER') return 0;
    if (b?.discountPct === undefined || b.discountPct === null || `${b.discountPct}`.trim?.() === '') return 0;
    const n = Number(b.discountPct);
    if (!Number.isInteger(n) || n < 0 || n > 100) fail('نسبة خصم العميل غير صحيحة.', 'اكتب رقم صحيح من 0 لـ 100، أو سيبها فاضية.');
    return n;
  }

  /** A customer's phone in one shape, never shared by two active customers. excludeId skips the customer being edited. */
  private async customerPhone(raw: string | undefined, excludeId?: number): Promise<string | null> {
    if (!(raw ?? '').trim()) return null;
    const phone = normalisePhone(raw);
    if (!phone) fail('رقم التليفون غير صحيح.', 'اكتب رقم موبايل مصري 11 رقم يبدأ بـ 01، أو سيب الخانة فاضية.');
    const other = await this.db.party.findFirst({ where: { kind: 'CUSTOMER', active: true, phone, ...(excludeId ? { id: { not: excludeId } } : {}) }, select: { name: true } });
    if (other) fail(`الرقم ده مسجل للعميل «${other.name}».`, 'افتح العميل ده بدل ما تعمل واحد جديد، أو اكتب رقم تاني.', 409);
    return phone;
  }

  @Need('reports') @Post() async add(@Body() b: { name?: string; phone?: string; kind?: string; discountPct?: number; code?: string; address?: string }) {
    const name = (b.name ?? '').trim(), kind = b.kind === 'SUPPLIER' ? 'SUPPLIER' : 'CUSTOMER';
    if (!name || name.length > 60) fail('الاسم غير صحيح.', 'اكتب الاسم (حتى 60 حرف).');
    if (await this.db.party.findUnique({ where: { activityId_kind_name: { activityId: act(), kind, name } } })) fail('الاسم ده موجود قبل كده.', 'افتح الحساب الموجود.', 409);
    // a phone is stored in ONE shape (the loyalty count is keyed by it), refused when it is junk, and never shared by two customers
    let phone: string | null = null;
    if ((b.phone ?? '').trim() && kind === 'SUPPLIER') phone = b.phone!.trim(); // a supplier may have a landline: kept as typed
    else if ((b.phone ?? '').trim()) phone = await this.customerPhone(b.phone);
    return this.db.party.create({ data: { activityId: act(),  name, kind, phone, discountPct: this.discountPctOf(b, kind),
      code: this.codeOf(b), address: this.addressOf(b) } });
  }

  /** Edit a customer's name, phone or standing discount (suppliers: name and phone only). */
  @Need('reports') @Patch(':id') async update(@Param('id', ParseIntPipe) id: number, @Body() b: { name?: string; phone?: string; discountPct?: number; code?: string; address?: string }) {
    const p = await this.db.party.findUnique({ where: { id } });
    if (!p) fail('الحساب ده مش موجود.', 'حدّث القايمة.', 404);
    const data: any = {};
    if (b.name !== undefined) {
      const name = (b.name ?? '').trim();
      if (!name || name.length > 60) fail('الاسم غير صحيح.', 'اكتب الاسم (حتى 60 حرف).');
      const clash = await this.db.party.findFirst({ where: { activityId: act(), kind: p.kind, name, id: { not: id } } });
      if (clash) fail('الاسم ده موجود قبل كده.', 'افتح الحساب الموجود.', 409);
      data.name = name;
    }
    if (b.phone !== undefined) {
      data.phone = p.kind === 'SUPPLIER' ? (b.phone ?? '').trim() || null : await this.customerPhone(b.phone, id);
    }
    if (b.discountPct !== undefined) data.discountPct = this.discountPctOf(b, p.kind);
    if (b.code !== undefined) data.code = this.codeOf(b);
    if (b.address !== undefined) data.address = this.addressOf(b);
    if (!Object.keys(data).length) fail('مفيش تعديل.', 'غيّر الاسم أو التليفون أو الخصم الأول.');
    return this.db.party.update({ where: { id }, data });
  }

  /** One date typed by the owner, read in the shop's own clock: «من» starts at 00:00 that day, «إلى» ends at 00:00 the day after. */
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

  /**
   * One account, read as a real statement: every movement that moves the balance, oldest first, with the balance
   * after it. The balance starts at zero (or at «رصيد أول المدة» when a period is asked for) and is added forward,
   * never subtracted back from a total. The last figure of the statement and the «المتبقي» on the screen are the
   * same sum, so they cannot disagree.
   *
   * Which line counts is decided once, here: a credit sale adds what stayed unpaid, a return takes back the part
   * that cancelled the debt, a payment takes money off, and a reversal undoes its own line. A reversed line stays on
   * the statement (struck through) and its own cancelling line sits under it, so it moves the balance exactly once.
   * A «بضاعة» line that a purchase invoice wrote is carried by the invoice line, not counted twice; the same for a
   * purchase return, which is carried by its return document.
   */
  private async balanceOf(id: number, from?: string, to?: string) {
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

  /** Every account with what is still open: customers owe us (receivables), we owe suppliers (payables). */
  @Need('reports') @Get('balances') async balances() {
    const out: any[] = [];
    for (const p of await this.db.party.findMany({ where: { active: true }, orderBy: { name: 'asc' } })) {
      const st = await this.balanceOf(p.id);
      out.push({ id: p.id, name: p.name, phone: p.phone, kind: p.kind, remainingPiasters: st.remainingPiasters });
    }
    return { rows: out.filter(r => r.remainingPiasters !== 0),
      receivablesPiasters: out.filter(r => r.kind === 'CUSTOMER' && r.remainingPiasters > 0).reduce((a, r) => a + r.remainingPiasters, 0),
      // customers who are in credit (a return refunded more than they owed): their own line, never netted off
      customerCreditsPiasters: out.filter(r => r.kind === 'CUSTOMER' && r.remainingPiasters < 0).reduce((a, r) => a - r.remainingPiasters, 0),
      payablesPiasters: out.filter(r => r.kind === 'SUPPLIER' && r.remainingPiasters > 0).reduce((a, r) => a + r.remainingPiasters, 0) };
  }

  /**
   * كشف حساب كامل لكل عميل في ملف واحد: كل عميل صفحته، فيها فواتيره (الإجمالي/المدفوع/الباقي)،
   * ودفعاته بتاريخها، وأقساطه لو عليه، والإجمالي في آخر الصفحة.
   *
   * الأرقام مش محسوبة هنا تاني: bought/paid/remaining بتيجي من balanceOf، اللي الشاشة بتقرا منه،
   * فالكشف اللي على الورق واللي على الشاشة ميقدرش يختلفوا. التفصيل اللي تحت كل رقم (فواتير ودفعات
   * وأقساط) بيتقرا من نفس الجداول اللي balanceOf بيقرا منها.
   *
   * ids (اختياري) بيحدد العملاء بترتيب الشاشة؛ من غيره بيرجع كل العملاء النشطين.
   */
  @Need('reports') @Get('statements') async statements(@Query('ids') ids?: string) {
    const wanted = (ids ?? '').split(',').map(s => Number(s.trim())).filter(n => Number.isInteger(n) && n > 0);
    const parties = await this.db.party.findMany({ where: { active: true, kind: 'CUSTOMER', ...(wanted.length ? { id: { in: wanted } } : {}) }, orderBy: { name: 'asc' } });
    const rows: any[] = [];
    for (const p of parties) {
      // كل حاجة من balanceOf: نفس الأرقام اللي على الشاشة بالحرف، ومفيش استعلام تاني بيحسبها من جديد
      const st = await this.balanceOf(p.id) as any;
      const entries = st.entries as any[];
      const sumKind = (k: string) => entries.filter(e => e.kind === k).reduce((a, e) => a + e.amountPiasters, 0);
      const invoices = st.invoices as any[];
      rows.push({
        id: p.id, name: p.name, phone: p.phone ?? '', code: p.code ?? '', address: p.address ?? '',
        boughtPiasters: st.boughtPiasters, paidPiasters: st.paidPiasters, remainingPiasters: st.remainingPiasters,
        // رصيد أول المدة مش فاتورة ولا دفعة، فبيطلع في سطر لوحده فوق الجدولين
        openingPiasters: sumKind('OPENING') - sumKind('OPENING_REVERSAL'),
        invoices,
        // الدفعات بس: سطر عكس الدفعة مش دفعة تانية، فبيتكتب على الدفعة نفسها «معكوسة» بدل ما يتكرر
        payments: entries.filter(e => e.kind === 'PAYMENT')
          .sort((a, b) => a.at.getTime() - b.at.getTime() || a.id - b.id)
          .map(e => ({ at: e.at, amountPiasters: e.amountPiasters, method: e.method, note: e.note ?? '', reversed: e.reversed })),
        // خطط التقسيط من نفس الفواتير، عشان جدول الأقساط على الورق هو اللي على الشاشة
        plans: invoices.filter(i => i.plan).map(i => ({ saleNumber: i.number, ...i.plan })),
        nextDueAt: st.nextDueAt, nextPiasters: st.nextPiasters, nextSaleNumber: st.nextSaleNumber,
        lateCount: st.lateCount, latePiasters: st.latePiasters,
      });
    }
    return { rows };
  }

  /** Statement: total bought (customer) / bought from supplier, paid, remaining. */
  /** The statement. from/to (YYYY-MM-DD) are the period the owner is looking at, both days included. */
  @Need('reports') @Get(':id') statement(@Param('id', ParseIntPipe) id: number, @Query('from') from?: string, @Query('to') to?: string) {
    return this.balanceOf(id, from?.trim() || undefined, to?.trim() || undefined);
  }

  @Need('reports') @Get() all() { return this.db.party.findMany({ where: { active: true }, orderBy: { name: 'asc' } }); }

  /** One small form: customer paid us, we paid the supplier, supplier delivered goods on account (purchase), a
   * customer's opening balance from the old books, or money the supplier handed back. */
  @Need('reports') @Post(':id/entry') async entry(@Param('id', ParseIntPipe) id: number, @Body() b: { kind?: string; amountPiasters?: number; note?: string; fromDrawer?: boolean; method?: string }, @Req() r: any) {
    const st = await this.balanceOf(id), supplier = st.party!.kind === 'SUPPLIER';
    const kind = ['PURCHASE', 'OPENING', 'SUPPLIER_REFUND'].includes(b.kind ?? '') ? (b.kind as string) : 'PAYMENT';
    if (kind === 'PURCHASE' && !supplier) fail('المشتريات للموردين بس.', 'اختار حساب مورّد.');
    if (kind === 'OPENING' && supplier) fail('الرصيد الافتتاحي للعملاء بس.', 'للمورّد استخدم «بضاعة اتسلمت (آجل)» أو سجّل فاتورة شراء.');
    if (kind === 'SUPPLIER_REFUND' && !supplier) fail('المبلغ المسترد بيتسجل على حساب مورّد بس.', 'اختار حساب مورّد.');
    if (!Number.isInteger(b.amountPiasters) || (b.amountPiasters as number) <= 0 || (b.amountPiasters as number) > 1_000_000_000_00) fail('المبلغ غير صحيح.', 'اكتب المبلغ بالأرقام (أكبر من صفر).');
    const amount = b.amountPiasters as number, note = (b.note ?? '').trim().slice(0, 200);
    if (kind === 'PAYMENT' && amount > st.remainingPiasters) fail(`المبلغ أكبر من المتبقي (${st.remainingPiasters / 100}).`, 'اكتب مبلغ لا يزيد عن المتبقي.');
    // a refund is not capped at what we owe: a supplier can hand back more than his balance, and the account then
    // flips to «لينا عنده» (the owner's rule). The screen warns when the balance changes side; it does not refuse.
    if ((kind === 'OPENING' || kind === 'SUPPLIER_REFUND') && note.length < 2) fail('السبب مطلوب.', 'اكتب سبب الحركة (مثلًا: رصيد افتتاحي من البرنامج القديم).');
    // كاش ولا كارت بنك: الكارت عمره ما بيلمس الدرج، والكاش بيمس الدرج لما يتحدد إنه منه
    const method = b.method === 'CARD' ? 'CARD' : 'CASH';
    let shiftId: number | null = null, drawer = 0;
    if ((kind === 'PAYMENT' || kind === 'SUPPLIER_REFUND') && method === 'CASH' && b.fromDrawer) {
      const s = await this.db.shift.findFirst({ where: { userId: r.user.sub, closedAt: null } });
      if (!s) fail('مفيش وردية مفتوحة عشان الدرج.', 'افتح وردية الأول، أو اختار «مش من الدرج».');
      // cash leaves the drawer when we pay a supplier, and comes into it when he gives money back
      shiftId = s!.id; drawer = kind === 'SUPPLIER_REFUND' ? amount : supplier ? -amount : amount;
    }
    const made = await this.db.$transaction(async tx => {
      const e = await tx.partyEntry.create({ data: { activityId: act(), partyId: id, at: new Date(), kind, amountPiasters: amount, method, note: note || null, drawerPiasters: drawer, shiftId, userId: r.user.sub } });
      if (kind === 'OPENING') await audit(tx, { userId: r.user.sub, action: 'party_opening_balance', ref: String(id), detail: `رصيد افتتاحي ${amount / 100}: ${note}`, amountPiasters: amount });
      if (kind === 'SUPPLIER_REFUND') await audit(tx, { userId: r.user.sub, action: 'party_supplier_refund', ref: String(id), detail: `مبلغ مسترد من المورد ${amount / 100}: ${note}`, amountPiasters: amount });
      return e;
    });
    // the balance after the line, and whether it changed side: the screen warns, it does not refuse
    const after = (await this.balanceOf(id)).remainingPiasters;
    return { ...made, remainingPiasters: after,
      flipped: st.remainingPiasters !== 0 && after !== 0 && (st.remainingPiasters > 0) !== (after > 0) };
  }

  /**
   * Undo a wrong payment the way accounting software does: the payment stays on the statement, and a second line
   * (عكس دفعة) cancels it, with a reason and who did it. Nothing is deleted or edited. A payment is reversed once.
   * If the payment went in or out of a drawer, the reversal moves the same cash back on the shift that is open now.
   */
  @Need('void_inv') @Post(':id/entry/:entryId/reverse') async reverse(@Param('id', ParseIntPipe) id: number, @Param('entryId', ParseIntPipe) entryId: number, @Body() b: { reason?: string }, @Req() r: any) {
    const reason = (b?.reason ?? '').trim();
    if (reason.length < 2) fail('سبب العكس مطلوب.', 'اكتب سبب العكس (مثلًا: اتسجلت على الحساب الغلط).');
    if (reason.length > 100) fail('سبب العكس طويل.', 'اكتبه في أقل من 100 حرف.');
    return await this.db.$transaction(async tx => {
      // the row is locked first: two reversals at once cannot both pass the "already reversed" check
      await tx.$queryRaw`SELECT id FROM "PartyEntry" WHERE id = ${entryId} AND "activityId" = ${act()} FOR UPDATE`;
      const e = await tx.partyEntry.findFirst({ where: { id: entryId, partyId: id, activityId: act() } });
      if (!e) fail('الحركة دي مش موجودة على الحساب ده.', 'حدّث كشف الحساب واختار الحركة من جديد.', 404);
      if (!REVERSIBLE.has(e!.kind))
        fail('اللي بيتعكس هو الدفعات والبضاعة اليدوية والرصيد الافتتاحي والمبلغ المسترد بس.', 'فواتير الشراء ومرتجعاتها بتتصحح من شاشتها (إلغاء الفاتورة أو مرتجع شراء).');
      if (e!.kind === 'PURCHASE') {
        // the «بضاعة» line a purchase invoice writes belongs to that invoice: it is corrected by voiding it or by a return
        const nums = await tx.purchase.findMany({ where: { supplierId: id }, select: { number: true } });
        if (nums.some(x => invoiceNote(x.number) === (e!.note ?? '')))
          fail('البضاعة دي جاية من فاتورة شراء.', 'صحّحها من شاشة فواتير الشراء: إلغاء الفاتورة، أو مرتجع شراء للكمية اللي رجعت.');
      }
      const done = await tx.partyEntry.findFirst({ where: { activityId: act(), reversesId: entryId } });
      if (done) fail('الحركة دي اتعكست قبل كده.', 'مفيش حاجة تانية تتعمل. لو لسه فيه خطأ سجّل الحركة الصح من جديد.', 409);
      let shiftId: number | null = null;
      if (e!.drawerPiasters !== 0) {
        const s = await tx.shift.findFirst({ where: { userId: r.user.sub, closedAt: null } });
        if (!s) fail('الدفعة دي كانت على الدرج ومفيش وردية مفتوحة.', 'افتح وردية الأول علشان الفلوس ترجع في الدرج.');
        shiftId = s!.id;
      }
      const [revKind, label, action] = REVERSE_OF[e!.kind];
      const rev = await tx.partyEntry.create({ data: { activityId: act(), partyId: id, at: new Date(), kind: revKind,
        amountPiasters: e!.amountPiasters, note: `${label} ${fmtDate(e!.at)}: ${reason}`.slice(0, 200),
        drawerPiasters: -e!.drawerPiasters, shiftId, userId: r.user.sub, reversesId: entryId } });
      await audit(tx, { userId: r.user.sub, action, ref: String(entryId),
        detail: `${label} ${e!.amountPiasters / 100}: ${reason}`, amountPiasters: e!.amountPiasters });
      return rev;
    });
  }
}
