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
import { PartyBalanceService, REVERSALS, REVERSIBLE, pad8, invoiceNote, ENTRY_LABEL, ENTRY_SIGN_CUSTOMER, ENTRY_SIGN_SUPPLIER, SOURCE_RANK, Move } from './party-balance.service';

const fmtDate = (d: Date) => d.toISOString().slice(0, 10);
// the cancelling line each reversible kind writes: its own kind, the Arabic label, and the log action
const REVERSE_OF: Record<string, [string, string, string]> = {
  PAYMENT: ['PAYMENT_REVERSAL', 'عكس دفعة', 'party_payment_reverse'],
  PURCHASE: ['PURCHASE_REVERSAL', 'عكس بضاعة', 'party_purchase_reverse'],
  OPENING: ['OPENING_REVERSAL', 'عكس رصيد افتتاحي', 'party_opening_reverse'],
  SUPPLIER_REFUND: ['SUPPLIER_REFUND_REVERSAL', 'عكس مبلغ مسترد', 'party_supplier_refund_reverse'],
};
// the note every purchase invoice writes on the «بضاعة» line it creates (same shape as purchases.service)
import { LoyaltyService } from '../loyalty/loyalty.service';

/** Optional customer / supplier accounts. A plain cash sale never needs one. */
@Controller('parties')
export class PartiesController {
  constructor(private db: PrismaService, private loyalty: LoyaltyService, private balance: PartyBalanceService) {}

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
      select: { id: true, name: true, phone: true, kind: true, discountPct: true, code: true, address: true, creditLimitPiasters: true }, orderBy: { name: 'asc' } });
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

  @Need('reports') @Post() async add(@Body() b: { name?: string; phone?: string; kind?: string; discountPct?: number; code?: string; address?: string; creditLimitPiasters?: number | null }) {
    const name = (b.name ?? '').trim(), kind = b.kind === 'SUPPLIER' ? 'SUPPLIER' : 'CUSTOMER';
    if (!name || name.length > 60) fail('الاسم غير صحيح.', 'اكتب الاسم (حتى 60 حرف).');
    if (await this.db.party.findUnique({ where: { activityId_kind_name: { activityId: act(), kind, name } } })) fail('الاسم ده موجود قبل كده.', 'افتح الحساب الموجود.', 409);
    // a phone is stored in ONE shape (the loyalty count is keyed by it), refused when it is junk, and never shared by two customers
    let phone: string | null = null;
    if ((b.phone ?? '').trim() && kind === 'SUPPLIER') phone = b.phone!.trim(); // a supplier may have a landline: kept as typed
    else if ((b.phone ?? '').trim()) phone = await this.customerPhone(b.phone);
    return this.db.party.create({ data: { activityId: act(),  name, kind, phone, discountPct: this.discountPctOf(b, kind),
      code: this.codeOf(b), address: this.addressOf(b), creditLimitPiasters: this.creditLimitOf(b.creditLimitPiasters) } });
  }

  /** Edit a customer's name, phone or standing discount (suppliers: name and phone only). */
  @Need('reports') @Patch(':id') async update(@Param('id', ParseIntPipe) id: number, @Body() b: { name?: string; phone?: string; discountPct?: number; code?: string; address?: string; creditLimitPiasters?: number | null }) {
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
    if (b.creditLimitPiasters !== undefined) data.creditLimitPiasters = this.creditLimitOf(b.creditLimitPiasters);
    if (!Object.keys(data).length) fail('مفيش تعديل.', 'غيّر الاسم أو التليفون أو الخصم الأول.');
    return this.db.party.update({ where: { id }, data });
  }

  /** حد الائتمان: فاضي (null) = من غير حد. أي رقم سالب أو مش صحيح بيترفض برسالة فيها الحل. */
  private creditLimitOf(v: number | null | undefined): number | null {
    if (v === null || v === undefined || `${v}`.trim() === '') return null;
    const n = Number(v);
    if (!Number.isInteger(n) || n < 0) fail('حد الائتمان غير صحيح.', 'اكتب مبلغ صحيح بالجنيه (صفر أو أكبر)، أو سيب الخانة فاضية يعني من غير حد.');
    return n;
  }

  /** One date typed by the owner, read in the shop's own clock: «من» starts at 00:00 that day, «إلى» ends at 00:00 the day after. */


  /** Every account with what is still open: customers owe us (receivables), we owe suppliers (payables). */
  @Need('reports') @Get('balances') async balances() {
    const out: any[] = [];
    for (const p of await this.db.party.findMany({ where: { active: true }, orderBy: { name: 'asc' } })) {
      const st = await this.balance.statement(p.id);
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
      const st = await this.balance.statement(p.id) as any;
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
    return this.balance.statement(id, from?.trim() || undefined, to?.trim() || undefined);
  }

  @Need('reports') @Get() all() { return this.db.party.findMany({ where: { active: true }, orderBy: { name: 'asc' } }); }

  /** One small form: customer paid us, we paid the supplier, supplier delivered goods on account (purchase), a
   * customer's opening balance from the old books, or money the supplier handed back. */
  @Need('reports') @Post(':id/entry') async entry(@Param('id', ParseIntPipe) id: number, @Body() b: { kind?: string; amountPiasters?: number; note?: string; fromDrawer?: boolean; method?: string }, @Req() r: any) {
    const st = await this.balance.statement(id), supplier = st.party!.kind === 'SUPPLIER';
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
    const after = (await this.balance.statement(id)).remainingPiasters;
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
