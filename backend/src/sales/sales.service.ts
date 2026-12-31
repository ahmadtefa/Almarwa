import { HttpException, Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { activityId as act } from '../common/activity-context';
import { StockService } from '../stock/stock.service';
import { fail } from '../common/errors';
import { isPaired, saleRefusal } from '../kayan/paired';
import { lineAmount } from '../common/money';
import { AuthService } from '../auth/auth.service';
import { can } from '../auth/permissions';
import { normalisePhone } from '../common/phone';
import { audit } from '../common/audit';
import { businessDate, businessDayWindow } from '../kayan/kayan-map';
import { KayanService } from '../kayan/kayan.service';
import { schedule } from '../installments/installments.controller';
import { PRICE_DEFAULTS, instalmentPrice, pctOf } from '../common/pricing';
import { PartyBalanceService } from '../parties/party-balance.service';

export interface ReturnInput {
  lines?: { saleLineId: number; qty: number }[];
  reason?: string;
  method?: 'SAME' | 'CASH' | 'CARD';
  damaged?: boolean;
  approver?: { username: string; password: string };
  clientKey?: string;
}

export interface SaleInput {
  /** موافقة مدير/مالك (اسم وكلمة مرور) على تعدية حد ائتمان العميل. */
  approver?: { username: string; password: string };
  lines: { itemId: number; qty: number; unitId?: number; lineDiscountPiasters?: number; unitPricePiasters?: number; overridePricePiasters?: number; priceList?: 'RETAIL' | 'WHOLESALE' | 'INSTALMENT' }[];
  /** التقسيط: عدد الشهور اللي بيحدد سعر السطور (سعر التقسيط بيتحسب هنا، مش في الشاشة). */
  installmentMonths?: number;
  clientKey?: string;
  discountPiasters?: number;
  partyId?: number;
  cashPiasters?: number;
  cardPiasters?: number;
  /** محفظة (فودافون كاش) وإنستاباي: زي الكارت، مابيدخلوش الدرج. */
  walletPiasters?: number;
  instapayPiasters?: number;
  /** The optional phone number typed at payment: keys the loyalty count, and ties the sale to the customer when it matches one. */
  loyaltyPhone?: string;
  /** التقسيط: الباقي بعد المقدم بيتقسم على أقساط على حساب العميل (محتاج عميل، زي أي دفع ناقص). */
  installments?: { count?: number; every?: 'MONTH' | 'HALF_MONTH'; firstDueAt?: string };
}

@Injectable()
export class SalesService {
  constructor(private db: PrismaService, private stock: StockService, private auth: AuthService, private kayan: KayanService,
    private partyBalance: PartyBalanceService) {}

  async create(userId: number, input: SaleInput) {
    const key = typeof input.clientKey === 'string' && input.clientKey.length > 0 && input.clientKey.length <= 100 ? input.clientKey : undefined;
    // Retry after a dropped connection: the same key returns the sale that was already saved (never a second one).
    if (key) {
      const prev = await this.db.sale.findUnique({ where: { activityId_clientKey: { activityId: act(), clientKey: key } }, include: { lines: true } });
      if (prev && prev.userId === userId) return prev;
    }
    try {
      return await this.createNew(userId, input, key);
    } catch (e: any) {
      if (key && e?.code === 'P2002') { // two identical requests at once: the loser returns the winner's sale
        const prev = await this.db.sale.findUnique({ where: { activityId_clientKey: { activityId: act(), clientKey: key } }, include: { lines: true } });
        if (prev && prev.userId === userId) return prev;
      }
      throw e;
    }
  }

  private async createNew(userId: number, input: SaleInput, clientKey?: string) {
    if (!input.lines?.length) fail('الفاتورة فاضية.', 'أضف صنف واحد على الأقل.');
    const shift = await this.db.shift.findFirst({ where: { userId, closedAt: null } });
    if (!shift) fail('مفيش وردية مفتوحة.', 'افتح وردية بالضغط على «فتح وردية» وبعدين ابدأ البيع.');

    // A device the office no longer recognises does not sell (409 row 73, scenario 5.6).
    const refused = await saleRefusal(this.db);
    if (refused) fail(refused.problem, refused.fix, 409);

    const saved = await this.db.$transaction(async tx => {
      const ids = [...new Set(input.lines.map(l => l.itemId))].sort((a, b) => a - b); // fixed order: no deadlocks
      const items = await tx.item.findMany({ where: { id: { in: ids }, active: true } });
      const byId = new Map(items.map(i => [i.id, i]));
      // قوايم سعر الكمية (اختيارية): مفيش صفوف = السعر العادي زي ما هو
      const tierRows = await tx.itemPriceTier.findMany({ where: { itemId: { in: [...byId.keys()] } }, orderBy: { minQty: 'asc' } });
      const tiersByItem = new Map<number, { minQty: number; pricePiasters: number }[]>();
      // سعر القايمة لسطر معيّن: شريحة الكمية لو موجودة، وإلا السعر العادي
      const tierPrice = (itemId: number, qty: number): number | null => {
        const fit = (tiersByItem.get(itemId) ?? []).filter(t => qty >= t.minQty).pop();
        return fit ? fit.pricePiasters : null;
      };
      for (const t of tierRows) {
        const list = tiersByItem.get(t.itemId) ?? [];
        list.push({ minQty: t.minQty, pricePiasters: t.pricePiasters });
        tiersByItem.set(t.itemId, list);
      }
      const unitIds = input.lines.map(l => l.unitId).filter((x): x is number => typeof x === 'number');
      const unitRows = unitIds.length ? await tx.itemUnit.findMany({ where: { id: { in: unitIds } } }) : [];
      const unitOf = (l: { itemId: number; unitId?: number }) => {
        if (l.unitId === undefined || l.unitId === null) return null;
        const u = unitRows.find(x => x.id === l.unitId && x.itemId === l.itemId);
        if (!u) fail('وحدة البيع دي اتغيرت أو اتشالت.', 'اختار الصنف تاني من البحث وحدد الوحدة.', 409);
        return u!;
      };
      // التقسيط: عدد الشهور هو اللي بيحدد السعر، فالسعر بيتحسب هنا من تكلفة الصنف ونسبة الشهر
      // (نسبة الصنف لو متسجلة، وإلا نسبة الإعدادات). الشاشة مش بتبعت سعر تقسيط خالص.
      const wantsInstalment = input.lines.some(l => l.priceList === 'INSTALMENT');
      const months = input.installmentMonths;
      if (wantsInstalment && (!Number.isInteger(months) || (months as number) < 1 || (months as number) > 60))
        fail('عدد شهور التقسيط غير صحيح.', 'اختار عدد شهور من 1 إلى 60 من شاشة البيع.');
      const instSetting = wantsInstalment ? (await tx.setting.findUnique({ where: { key: 'marginInstMonthlyPct' } }))?.value : undefined;
      // The cashier screen sends the price it showed. If it changed since the scan, stop and tell the screen the new prices.
      // A line with an explicit override (price_edit permission) is exempt: its price comes from the override below.
      // An instalment line is exempt too: its price is not a list price the screen showed, it is computed below.
      const changed = input.lines.flatMap(l => {
        const it = byId.get(l.itemId);
        const base = unitOf(l)?.pricePiasters ?? it?.pricePiasters;
        // سطر ليه شريحة كمية: الفرق بين سعر الشاشة والشريحة مش «سعر اتغير»، فمش بنوقف البيع عليه
        const tier = unitOf(l) || l.priceList === 'WHOLESALE' || l.priceList === 'INSTALMENT' ? null : tierPrice(l.itemId, l.qty);
        const cur = tier ?? base;
        return it && l.overridePricePiasters === undefined && l.priceList !== 'INSTALMENT' && tier == null && l.unitPricePiasters !== undefined && l.unitPricePiasters !== cur
          ? [{ itemId: it.id, name: it.name, oldPrice: l.unitPricePiasters, newPrice: cur as number }] : [];
      });
      if (changed.length) {
        const what = `سعر «${changed[0].name}» اتغير من ${changed[0].oldPrice / 100} لـ ${changed[0].newPrice / 100}${changed.length > 1 ? ` (و${changed.length - 1} أصناف تانية)` : ''}.`;
        const fix = 'الأسعار اتحدّثت في الفاتورة. راجع الإجمالي واضغط دفع تاني.';
        throw new HttpException({ message: `${what} ${fix}`, what, fix, code: 'PRICE_CHANGED', changes: changed }, 409);
      }
      const user = await tx.user.findUnique({ where: { id: userId } });
      // the optional number at payment: normalised once, never a customer record on its own
      let loyaltyPhone: string | null = null;
      if (input.loyaltyPhone !== undefined && input.loyaltyPhone !== null && `${input.loyaltyPhone}`.trim() !== '') {
        loyaltyPhone = normalisePhone(input.loyaltyPhone);
        if (!loyaltyPhone) fail('رقم التليفون غير صحيح.', 'اكتب رقم موبايل مصري 11 رقم يبدأ بـ 01، أو سيب الخانة فاضية.');
      }
      // a number that matches a customer ties the sale to him, so his balance and his total land in the right place
      let partyForSale: number | null = null, cardPct = 0;
      if (input.partyId) partyForSale = input.partyId;
      else if (loyaltyPhone) {
        const byPhone = await tx.party.findFirst({ where: { kind: 'CUSTOMER', active: true, phone: loyaltyPhone }, select: { id: true, discountPct: true } });
        if (byPhone) { partyForSale = byPhone.id; cardPct = byPhone.discountPct; }
      }
      let subtotal = 0, grossAll = 0, lineDiscAll = 0;
      const overriddenLines: string[] = [];
      // Paired, the office owns the item: a stopped item is refused with the
      // office's own words (409 row 70) instead of a generic line.
      if (await isPaired(tx)) {
        for (const l of input.lines.filter(x => !byId.get(x.itemId))) {
          const row = await tx.item.findUnique({ where: { id: l.itemId }, select: { name: true } });
          if (row) fail(`الصنف ${row.name} موقوف، ومش هينفع يتباع.`, 'حذف الصنف من الفاتورة، أو تفعيله من شاشة الأصناف لو مسموح.');
        }
      }
      const lines = input.lines.map(l => {
        const it = byId.get(l.itemId);
        if (!it) fail('صنف في الفاتورة مش موجود أو متوقف.', 'احذفه من الفاتورة وجرّب تاني.');
        if (!Number.isInteger(l.qty) || l.qty <= 0) fail(`كمية «${it!.name}» غير صحيحة.`, it!.unitType === 'WEIGHT' ? 'اكتب الوزن بالجرام (رقم صحيح أكبر من صفر).' : 'اكتب عدد صحيح أكبر من صفر.');
        const ld = l.lineDiscountPiasters ?? 0;
        const u = unitOf(l), factor = u?.factor ?? 1;
        const priceList = l.priceList === 'WHOLESALE' ? 'WHOLESALE' : l.priceList === 'INSTALMENT' ? 'INSTALMENT' : 'RETAIL';
        // a wholesale line uses the item's wholesale price when it has one, otherwise the retail price
        const retailPrice = u?.pricePiasters ?? it!.pricePiasters;
        let list = priceList === 'WHOLESALE' && !u && it!.wholesalePricePiasters > 0 ? it!.wholesalePricePiasters : retailPrice;
        // سعر بيتغيّر بالكمية: بياخد أعلى شريحة الكمية بتاعتها وصلت، وسطر الجملة والتقسيط مابيتغيّروش
        if (priceList === 'RETAIL' && !u) {
          const t = tierPrice(it!.id, l.qty);
          if (t != null) list = t;
        }
        let price = list, overridden = false;
        if (priceList === 'INSTALMENT') {
          // سعر التقسيط = سعر البيع (الكاش) × (1 + نسبة الشهر × الشهور)، لأقرب قرش
          const pct = pctOf(it!.marginInstMonthlyPct, instSetting, PRICE_DEFAULTS.marginInstMonthlyPct);
          price = instalmentPrice(retailPrice, pct, months as number);
          if (price <= 0) fail(`سعر التقسيط لـ«${it!.name}» مش متحدد.`, 'سجّل سعر بيع للصنف، أو ظبط نسبة التقسيط من الإعدادات.');
        }
        if (l.overridePricePiasters !== undefined && priceList !== 'INSTALMENT') {
          if (!Number.isInteger(l.overridePricePiasters) || l.overridePricePiasters < 0 || l.overridePricePiasters > 1_000_000_000)
            fail(`السعر الجديد لـ«${it!.name}» غير صحيح.`, 'اكتب السعر بالأرقام (صفر أو أكبر).');
          price = l.overridePricePiasters as number;
          overridden = price !== list;
          if (overridden && !can(user!, 'price_edit')) fail('تغيير السعر مش متاح ليك.', 'اطلب من المدير أو صاحب المحل يغيّر السعر.', 403);
          if (overridden) overriddenLines.push(`«${it!.name}» من ${list / 100} لـ ${price / 100}`);
        }
        const gross = lineAmount(it!.unitType, price, l.qty);
        if (ld < 0 || ld > gross) fail(`خصم «${it!.name}» غير صحيح.`, 'الخصم لازم يكون من صفر لحد سعر السطر.');
        subtotal += gross - ld; grossAll += gross; lineDiscAll += ld;
        return { itemId: it!.id, qty: l.qty, unitPricePiasters: price, unitCostPiasters: it!.costPiasters * factor, unitName: u?.name ?? null, unitFactor: factor, lineDiscountPiasters: ld, unitType: it!.unitType,
          listPricePiasters: overridden ? list : null, priceEditedById: overridden ? userId : null, priceList };
      });
      const discount = input.discountPiasters ?? 0;
      if (discount < 0 || discount > subtotal) fail('خصم الفاتورة غير صحيح.', 'الخصم لازم يكون من صفر لحد إجمالي الفاتورة.');
      // The cashier's ceiling as the owner set it: no limit, a percentage of the total before any
      // discount, or a money amount on the discount itself. A shop that saved a percentage before
      // the mode existed keeps it; a shop that never set anything has no limit.
      const capRows = await tx.setting.findMany({ where: { key: { in: ['maxDiscountMode', 'maxDiscountPct', 'maxDiscountAmountPiasters'] } } });
      const capMap = new Map(capRows.map((r: any) => [r.key, r.value]));
      const capMode = capMap.get('maxDiscountMode') === 'PCT' || capMap.get('maxDiscountMode') === 'AMOUNT' || capMap.get('maxDiscountMode') === 'NONE'
        ? String(capMap.get('maxDiscountMode'))
        : (capMap.has('maxDiscountPct') ? 'PCT' : 'NONE');
      const maxPct = Number(capMap.get('maxDiscountPct') ?? 0);
      const maxAmount = Number(capMap.get('maxDiscountAmountPiasters') ?? 0);
      // the customer's standing discount was set by the owner on his card: it is pre-approved, so it is
      // outside the cashier's cap and outside the «خصم فوق الحد» log. Anything beyond it follows the usual rules.
      const cardDisc = cardPct > 0 ? Math.round((subtotal * cardPct) / 100) : 0;
      const isCardDisc = cardDisc > 0 && discount === cardDisc && lineDiscAll === 0;
      const cappedDisc = isCardDisc ? 0 : discount + lineDiscAll;
      // the cap covers line discounts AND the invoice discount together
      const overPctCap = capMode === 'PCT' && cappedDisc * 100 > grossAll * maxPct;
      const overAmountCap = capMode === 'AMOUNT' && cappedDisc > maxAmount;
      if (!can(user!, 'discount_unlimited') && (overPctCap || overAmountCap))
        fail(capMode === 'AMOUNT' ? `الخصم أكبر من المسموح (${(maxAmount / 100).toFixed(2)}).` : `الخصم أكبر من المسموح (${maxPct}%).`, 'قلّل الخصم أو اطلب صاحب المحل.', 403);
      const total = subtotal - discount;
      // VAT snapshot at sale time: prices are tax-inclusive, so the receipt shows the split from the stored rate
      // Tax is computed only when the shop says it is registered: the rate is kept while it is off,
      // so turning registration back on restores the same percentage without retyping it.
      const taxRows = await tx.setting.findMany({ where: { key: { in: ['vatRegistered', 'vatPct'] } } });
      const taxMap = new Map(taxRows.map((r: any) => [r.key, r.value]));
      const vatPct = taxMap.get('vatRegistered') === '1' ? Number(taxMap.get('vatPct') ?? 0) : 0;
      const vatPiasters = vatPct > 0 ? Math.round((total * vatPct) / (100 + vatPct)) : 0;
      const cash = input.cashPiasters ?? total, card = input.cardPiasters ?? 0;
      const wallet = input.walletPiasters ?? 0, instapay = input.instapayPiasters ?? 0;
      if (cash < 0 || card < 0 || wallet < 0 || instapay < 0) fail('مبلغ الدفع غير صحيح.', 'كل مبلغ لازم يكون صفر أو أكبر.');
      if (card + wallet + instapay > total) fail(`الدفع بالكارت والمحفظة والإنستاباي أكبر من إجمالي الفاتورة (${(total / 100).toFixed(2)}).`,
        'قلّل المبالغ غير النقدية، أو خلّي الباقي في خانة النقدي.');
      const paidAll = cash + card + wallet + instapay;
      let credit = 0, creditApprovedById: number | undefined, creditOverPiasters = 0;
      if (paidAll < total) {
        // unpaid rest goes on a customer's account: only owner/manager, and only for a registered customer
        const party = partyForSale ? await tx.party.findUnique({ where: { id: partyForSale } }) : null;
        if (!party || party.kind !== 'CUSTOMER' || !party.active) fail(`المدفوع أقل من الإجمالي بمقدار ${(total - cash - card) / 100}.`, 'زوّد المبلغ المدفوع، أو اختار عميل لو الباقي آجل.');
        if (!can(user!, 'credit_sale')) fail('البيع الآجل مش متاح للكاشير.', 'اطلب من المدير أو صاحب المحل يكمل الفاتورة.', 403);
        // the phone is how a customer is known (in Lite and at KAYAN alike): a credit with no phone has no owner
        if (!(party.phone ?? '').trim()) fail('البيع الآجل محتاج رقم تليفون للعميل.', 'ضيف رقم التليفون في بطاقة العميل، أو اختار عميل عنده رقم.');
        credit = total - paidAll;
        // حد الائتمان اللي المالك حطّه على بطاقة العميل (فاضي = من غير حد، وسلوك المحل زي ما هو).
        // الرصيد بييجي من نفس مكان كشف الحساب (PartyBalanceService)، فمفيش رقمين مختلفين للرصيد.
        if (party.creditLimitPiasters != null) {
          const limit = party.creditLimitPiasters;
          const used = await this.partyBalance.remaining(party.id);
          const after = used + credit;
          if (after > limit) {
            const m = (v: number) => (v / 100).toFixed(2);
            if (!input.approver?.username) {
              const what = `العميل «${party.name}» عدّى حد الائتمان: الحد ${m(limit)}، المستخدم ${m(used)}، والزيادة المطلوبة ${m(credit)} اللي عدّت الحد بـ ${m(after - limit)}.`;
              const fix = 'حصّل من العميل الأول، أو قلّل الآجل، أو خلي المدير أو المالك يوافق بالاسم وكلمة المرور.';
              throw new HttpException({ message: `${what} ${fix}`, what, fix, code: 'NEEDS_APPROVAL' }, 403);
            }
            creditApprovedById = await this.auth.verifyApprover(input.approver.username, input.approver.password ?? '');
            creditOverPiasters = after - limit;
          }
        }
      }
      // الباقي بيتحسب من النقدي بس: المحفظة والكارت والإنستاباي مابيرجعوش فكة
      const change = Math.max(0, paidAll - total);
      if (change > cash) fail('الباقي أكبر من النقدي.', 'قلّل مبلغ الكارت أو المحفظة، أو زوّد النقدي.');

      // gapless receipt number (row lock serialises concurrent sales; short transaction)
      const counter = `sale:${act()}`; // the receipt counter belongs to the activity: each activity starts at 1
      await tx.$executeRaw`INSERT INTO "Counter" (name, value) VALUES (${counter}, 0) ON CONFLICT (name) DO NOTHING`; // two first sales at once must not clash
      const c = await tx.$queryRaw<{ value: number }[]>`UPDATE "Counter" SET value = value + 1 WHERE name = ${counter} RETURNING value`;
      // براند القسم وقت الإصدار: الفاتورة بتاخد نسخة منه، فطباعة قديمة بتفضل باسمها ولوجوها
      const brand = await tx.activityBrand.findFirst({ where: { activityId: act() }, orderBy: [{ createdAt: 'desc' }, { id: 'desc' }] });
      const sale = await tx.sale.create({ data: {
        activityId: act(), number: c[0].value, clientKey, loyaltyPhone, partyId: partyForSale, creditPiasters: credit, shiftId: shift!.id, userId, subtotalPiasters: subtotal, discountPiasters: discount,
        totalPiasters: total, cashPiasters: cash, cardPiasters: card, walletPiasters: wallet, instapayPiasters: instapay, changePiasters: change, vatPct, vatPiasters, brandId: brand?.id ?? null,
        lines: { create: lines.map(({ unitType, ...rest }) => rest) } }, include: { lines: true } });
      // موافقة على تعدية حد الائتمان: بتتسجل في سجل العمليات باسم اللي وافق
      if (creditApprovedById) await audit(tx, { userId, action: 'credit_limit_override', ref: String(sale.number),
        detail: `فاتورة آجلة ${(credit / 100).toFixed(2)} عدّت الحد بـ ${(creditOverPiasters / 100).toFixed(2)} — وافق عليها المستخدم ${creditApprovedById}`,
        amountPiasters: credit });
      // التقسيط: نفس الباقي اللي اتسجل على العميل بيتقسم على أقساط بتاريخ أول قسط، كله في نفس المعاملة
      if (input.installments) {
        if (credit <= 0) fail('التقسيط محتاج مبلغ متبقي على العميل.', 'اكتب مقدم أقل من إجمالي الفاتورة، أو شيل التقسيط.');
        const count = Number(input.installments.count);
        if (!Number.isInteger(count) || count < 1 || count > 60) fail('عدد الأقساط غير صحيح.', 'اكتب عدد أقساط من 1 لـ60.');
        const every = input.installments.every === 'HALF_MONTH' ? 'HALF_MONTH' : 'MONTH';
        const first = new Date(String(input.installments.firstDueAt ?? ''));
        if (Number.isNaN(first.getTime())) fail('تاريخ أول قسط غير صحيح.', 'اختار تاريخ أول قسط.');
        await tx.installmentPlan.create({ data: { activityId: act(), saleId: sale.id, partyId: partyForSale!, totalPiasters: credit,
          downPiasters: cash + card, count, every, firstDueAt: first, userId, installments: { create: schedule(credit, count, first, every) } } });
      }
      for (const l of [...lines].sort((a, b) => a.itemId - b.itemId))
        await this.stock.move(tx, l.itemId, 'SALE', -l.qty * l.unitFactor, userId, undefined, sale.id);
      if (loyaltyPhone) await this.countLoyalty(tx, loyaltyPhone, sale.id);
      if (overriddenLines.length) await audit(tx, { userId, action: 'price_override', ref: String(sale.number), detail: overriddenLines.join('، ') });
      // an item that was never received (or whose cost was never typed) sells at a cost of zero, so the profit on it
      // is unknown: the log keeps who sold it, when, which item and on which invoice
      const blind = [...new Set(input.lines.map(l => l.itemId))].filter(x => (byId.get(x)?.costPiasters ?? 0) === 0);
      if (blind.length)
        await audit(tx, { userId, action: 'sale_zero_cost', ref: String(sale.number),
          detail: `بيع بتكلفة صفر: ${blind.map(x => `${byId.get(x)!.name} (${input.lines.filter(l => l.itemId === x).reduce((a, l) => a + l.qty, 0)})`).join('، ')}` });
      if (cappedDisc > 0 && (overPctCap || overAmountCap))
        await audit(tx, { userId, action: 'discount_over', ref: String(sale.number), detail: `خصم ${cappedDisc / 100} على إجمالي ${grossAll / 100} (أكبر من ${capMode === 'AMOUNT' ? `${maxAmount / 100} جنيه` : `${maxPct}%`})`, amountPiasters: cappedDisc });
      return sale;
    });
    // the office hears about the sale at once, not on the queue's next turn
    this.kayan.nudge();
    return saved;
  }

  /**
   * Loyalty count for one phone: the retail value of its posted sales since its last reset, and a
   * notification when it crosses a tier. Wholesale lines never count, and nothing is ever discounted here.
   */
  private async countLoyalty(tx: any, phone: string, saleId: number) {
    const tiers = await this.loyaltyTiers(tx);
    if (!tiers.length) return;
    const reset = await tx.loyaltyReset.findFirst({ where: { phone }, orderBy: { at: 'desc' }, select: { at: true } });
    const from = reset?.at ?? new Date(0);
    const rows = await tx.$queryRaw<{ total: bigint | number }[]>`SELECT COALESCE(SUM(
        CASE WHEN l."priceList" = 'RETAIL'
          THEN (CASE WHEN i."unitType" = 'WEIGHT' THEN l."unitPricePiasters" * l.qty / 1000 ELSE l."unitPricePiasters" * l.qty END) - l."lineDiscountPiasters"
          ELSE 0 END), 0) AS total
      FROM "SaleLine" l JOIN "Sale" s ON s.id = l."saleId" JOIN "Item" i ON i.id = l."itemId"
      WHERE s."activityId" = ${act()} AND s."loyaltyPhone" = ${phone} AND s.status = 'POSTED' AND s.at > ${from}`;
    const total = Number(rows[0]?.total ?? 0);
    const sale = await tx.sale.findUnique({ where: { id: saleId }, include: { lines: { include: { item: true } } } });
    const thisSale = (sale?.lines ?? []).reduce((a: number, l: any) => a + (l.priceList === 'RETAIL'
      ? (l.item.unitType === 'WEIGHT' ? Math.round((l.unitPricePiasters * l.qty) / 1000) : l.unitPricePiasters * l.qty) - l.lineDiscountPiasters : 0), 0);
    const before = total - thisSale;
    const tierAt = (v: number) => tiers.filter((t: any) => v >= t.minPiasters).sort((a: any, b: any) => b.minPiasters - a.minPiasters)[0] ?? null;
    const was = tierAt(before), now = tierAt(total);
    if (now && (!was || now.minPiasters > was.minPiasters))
      await tx.loyaltyEvent.create({ data: { phone, tierName: now.name, totalPiasters: total } });
  }

  private async loyaltyTiers(tx: any) {
    const row = await tx.setting.findUnique({ where: { key: 'loyaltyTiers' } });
    try {
      const list = JSON.parse(row?.value ?? '[]');
      return Array.isArray(list) ? list.filter((t: any) => t && typeof t.name === 'string' && Number.isFinite(t.minPiasters) && t.minPiasters >= 0)
        .sort((a: any, b: any) => a.minPiasters - b.minPiasters) : [];
    } catch { return []; }
  }

  /**
   * Return (partly or fully) one receipt. Without `lines` everything still returnable comes back.
   * Refund = the share the customer really paid for those lines (line discount and invoice discount included),
   * so the sum of all returns of a receipt never exceeds what was paid.
   */
  async returnSale(userId: number, unlimited: boolean, number: number, input: ReturnInput = {}) {
    const key = typeof input.clientKey === 'string' && input.clientKey.length > 0 && input.clientKey.length <= 100 ? input.clientKey : undefined;
    if (key) {
      const prev = await this.db.saleReturn.findUnique({ where: { activityId_clientKey: { activityId: act(), clientKey: key } }, include: { lines: true, sale: true } });
      if (prev && prev.userId === userId) return this.returnResult(prev, prev.sale.number);
    }
    const reason = (input.reason ?? '').trim() || 'أخرى';
    if (reason.length > 100) fail('سبب المرتجع طويل.', 'اكتب سبب أقصر من 100 حرف.');
    const method = input.method ?? 'SAME';
    // موافقة على الرد بطريقة أكتر من اللي اتدفع بيها: بتتسجل في سجل العمليات
    let refundApprovedById: number | undefined, refundOverPiasters = 0;
    if (!['SAME', 'CASH', 'CARD'].includes(method)) fail('طريقة رد المبلغ غير صحيحة.', 'اختار نقدي أو كارت أو زي طريقة الدفع.');
    // the cash refund leaves the drawer of the shift that is open now, so it is counted on that shift
    const shift = await this.db.shift.findFirst({ where: { userId, closedAt: null } });
    if (!shift) fail('مفيش وردية مفتوحة.', 'افتح وردية الأول علشان المرتجع يتسجل على الدرج.');
    try {
      const out = await this.db.$transaction(async tx => {
        await tx.$queryRaw`SELECT id FROM "Sale" WHERE number = ${number} AND "activityId" = ${act()} FOR UPDATE`;
        const s = await tx.sale.findUnique({ where: { activityId_number: { activityId: act(), number } }, include: { lines: { include: { item: true }, orderBy: { id: 'asc' } }, returns: { include: { lines: true } } } });
        if (!s) fail('رقم الفاتورة مش موجود.', 'راجع الرقم المكتوب على الإيصال.', 404);
        if (s!.status === 'VOID') fail('الفاتورة دي ملغاة.', 'الفاتورة الملغاة ميتعملهاش مرتجع.');
        if (s!.status === 'RETURNED') fail('الفاتورة دي اترجعت قبل كده.', 'مفيش حاجة تانية تتعمل.');
        const doneQty = new Map<number, number>(), doneAmt = new Map<number, number>();
        for (const r of s!.returns) for (const l of r.lines) {
          doneQty.set(l.saleLineId, (doneQty.get(l.saleLineId) ?? 0) + l.qty);
          doneAmt.set(l.saleLineId, (doneAmt.get(l.saleLineId) ?? 0) + l.amountPiasters);
        }
        // net amount of every line after its own discount and its share of the invoice discount (cumulative rounding: shares add up exactly)
        const nets = s!.lines.map(l => lineAmount(l.item.unitType, l.unitPricePiasters, l.qty) - l.lineDiscountPiasters);
        const subtotal = nets.reduce((a, b) => a + b, 0);
        let cum = 0, prevShare = 0;
        const netAfter = new Map<number, number>();
        s!.lines.forEach((l, i) => {
          cum += nets[i];
          const share = subtotal > 0 ? Math.round((s!.discountPiasters * cum) / subtotal) : 0;
          netAfter.set(l.id, nets[i] - (share - prevShare)); prevShare = share;
        });
        const wanted = input.lines?.length ? input.lines
          : s!.lines.map(l => ({ saleLineId: l.id, qty: l.qty - (doneQty.get(l.id) ?? 0) })).filter(x => x.qty > 0);
        if (!wanted.length) fail('الفاتورة دي اترجعت قبل كده.', 'مفيش حاجة تانية تتعمل.');
        const seen = new Set<number>();
        const rows = wanted.map(w => {
          const l = s!.lines.find(x => x.id === w.saleLineId);
          if (!l || seen.has(w.saleLineId)) fail('صنف المرتجع مش من الفاتورة دي.', 'اختار أصناف من نفس الفاتورة بس، وكل صنف مرة واحدة.');
          seen.add(w.saleLineId);
          const remaining = l!.qty - (doneQty.get(l!.id) ?? 0);
          if (!Number.isInteger(w.qty) || w.qty <= 0) fail(`كمية مرتجع «${l!.item.name}» غير صحيحة.`, 'اكتب كمية أكبر من صفر.');
          if (w.qty > remaining) fail(`كمية مرتجع «${l!.item.name}» أكبر من المتبقي (${remaining}).`, 'قلّل الكمية. الأصناف اللي اترجعت قبل كده مش بترجع تاني.');
          const net = netAfter.get(l!.id)!, paidBack = doneAmt.get(l!.id) ?? 0;
          const amount = w.qty === remaining ? net - paidBack : Math.round((net * w.qty) / l!.qty);
          return { line: l!, qty: w.qty, amount: Math.max(0, amount) };
        });
        const total = rows.reduce((a, r) => a + r.amount, 0);

        // a cashier returns small, recent receipts alone; bigger or older ones need the owner or a manager
        let approvedById: number | undefined;
        if (!unlimited) {
          const st = async (k: string, d: string) => Number((await tx.setting.findUnique({ where: { key: k } }))?.value ?? d);
          const maxP = await st('cashierReturnMaxPiasters', '50000'), hours = await st('returnWindowHours', '24');
          const tooBig = total > maxP, tooOld = Date.now() - s!.at.getTime() > hours * 3600_000;
          if (tooBig || tooOld) {
            if (!input.approver?.username) {
              const what = tooBig ? `مبلغ المرتجع أكبر من حد الكاشير (${maxP / 100}).` : `الفاتورة أقدم من ${hours} ساعة.`;
              const fix = 'اطلب من المدير أو صاحب المحل يكتب اسمه وكلمة مروره للموافقة.';
              throw new HttpException({ message: `${what} ${fix}`, what, fix, code: 'NEEDS_APPROVAL' }, 403);
            }
            approvedById = await this.auth.verifyApprover(input.approver.username, input.approver.password ?? '');
          }
        }

        // a refund first cancels what the customer still owes on this receipt; only the rest goes back as money
        const offsetSoFar = s!.returns.reduce((a, r) => a + r.creditOffsetPiasters, 0);
        const offset = Math.min(total, Math.max(0, s!.creditPiasters - offsetSoFar));
        const moneyBack = total - offset;
        // how the money goes back
        const keptCash = s!.cashPiasters - s!.changePiasters;
        // اللي فضل من كل طريقة بعد المرتجعات اللي قبل كده: الرد مابيزيدش عن اللي اتدفع فعلًا
        const rem = {
          cash: Math.max(0, keptCash - s!.returns.reduce((a, r) => a + r.refundCashPiasters, 0)),
          card: Math.max(0, s!.cardPiasters - s!.returns.reduce((a, r) => a + r.refundCardPiasters, 0)),
          wallet: Math.max(0, s!.walletPiasters - s!.returns.reduce((a, r) => a + r.refundWalletPiasters, 0)),
          instapay: Math.max(0, s!.instapayPiasters - s!.returns.reduce((a, r) => a + r.refundInstapayPiasters, 0)),
        };
        let cash = 0, card = 0, wallet = 0, instapay = 0;
        // الرد بطريقة معيّنة مابيزيدش عن اللي اتدفع بيها فعلًا (وإلا الدرج بيطلع ناقص)،
        // والمدير أو المالك يقدر يوافق على استثناء ويتسجل في سجل العمليات.
        const m2 = (v: number) => (v / 100).toFixed(2);
        const paidMix = `الفاتورة اتدفعت نقدي ${m2(keptCash)} وكارت ${m2(s!.cardPiasters)} ومحفظة ${m2(s!.walletPiasters)} وإنستاباي ${m2(s!.instapayPiasters)}`;
        const allowMore = async (want: number, have: number, how: string) => {
          if (want <= have) return;
          const what = `${paidMix}، والمطلوب رده ${m2(moneyBack)} ${how} — يعني ${m2(want - have)} أكتر من اللي اتدفع بيه.`;
          const fix = 'اختار «زي طريقة الدفع»، أو قلّل مبلغ المرتجع، أو خلي المدير أو المالك يوافق على الاستثناء.';
          if (!input.approver?.username) throw new HttpException({ message: `${what} ${fix}`, what, fix, code: 'NEEDS_APPROVAL' }, 403);
          refundApprovedById = await this.auth.verifyApprover(input.approver.username, input.approver.password ?? '');
          refundOverPiasters = want - have;
        };
        if (method === 'CASH') {
          await allowMore(moneyBack, rem.cash, 'نقدي');
          cash = moneyBack;
        } else if (method === 'CARD') {
          await allowMore(moneyBack, rem.card, 'على الكارت');
          card = moneyBack;
        } else if (moneyBack > 0) {
          // زي طريقة الدفع: المبلغ بيتوزّع على الطرق اللي اتدفعت بنسب اللي فضل منها، والباقي بيقرّب لأكبر طريقة
          const keys = ['cash', 'card', 'wallet', 'instapay'] as const;
          const totalRem = keys.reduce((a, k) => a + rem[k], 0);
          if (totalRem <= 0) fail('مفيش مبلغ متبقي يترد منه على الفاتورة دي.', 'الفاتورة دي اتردّت بالكامل قبل كده.');
          const share: Record<string, number> = {};
          let left = moneyBack;
          for (const k of keys) { const v = Math.floor((moneyBack * rem[k]) / totalRem); share[k] = v; left -= v; }
          // الفكة اللي فضلت من التقريب تروح لأكبر طريقة اتدفع بيها
          const biggest = keys.filter(k => rem[k] > 0).sort((a, b) => rem[b] - rem[a])[0];
          share[biggest] += left;
          for (const k of keys) if (share[k] > rem[k]) fail('مبلغ المرتجع أكبر من اللي اتدفع في الفاتورة.', 'قلّل مبلغ المرتجع أو اختار طريقة رد تانية.');
          cash = share.cash; card = share.card; wallet = share.wallet; instapay = share.instapay;
        }

        const counter = `return:${act()}`;
        await tx.$executeRaw`INSERT INTO "Counter" (name, value) VALUES (${counter}, 0) ON CONFLICT (name) DO NOTHING`; // two first sales at once must not clash
        const c = await tx.$queryRaw<{ value: number }[]>`UPDATE "Counter" SET value = value + 1 WHERE name = ${counter} RETURNING value`;
        const doc = await tx.saleReturn.create({ data: {
          activityId: act(), number: c[0].value, saleId: s!.id, userId, approvedById, shiftId: shift!.id, reason, method: method as any, damaged: !!input.damaged,
          refundTotalPiasters: total, creditOffsetPiasters: offset, refundCashPiasters: cash, refundCardPiasters: card,
          refundWalletPiasters: wallet, refundInstapayPiasters: instapay, clientKey: key,
          lines: { create: rows.map(r => ({ saleLineId: r.line.id, itemId: r.line.itemId, qty: r.qty, amountPiasters: r.amount })) } }, include: { lines: true } });
        if (!input.damaged)
          for (const r of [...rows].sort((a, b) => a.line.itemId - b.line.itemId))
            await this.stock.returnFromSale(tx, r.line.itemId, r.qty * r.line.unitFactor, r.line.unitCostPiasters / r.line.unitFactor, userId, `مرتجع فاتورة ${number}`, s!.id);
        const allBack = s!.lines.every(l => (doneQty.get(l.id) ?? 0) + (rows.find(r => r.line.id === l.id)?.qty ?? 0) === l.qty);
        await tx.sale.update({ where: { id: s!.id }, data: { status: allBack ? 'RETURNED' : 'PARTIALLY_RETURNED', returnedAt: new Date() } });
        await audit(tx, { userId, action: 'return', ref: String(number), detail: `مرتجع رقم ${doc.number}: ${reason}`, amountPiasters: total });
        if (refundApprovedById) await audit(tx, { userId, action: 'refund_method_override', ref: String(number),
          detail: `رد ${(total / 100).toFixed(2)} بطريقة أكتر من اللي اتدفع بيها بـ ${(refundOverPiasters / 100).toFixed(2)} — وافق عليه المستخدم ${refundApprovedById}`,
          amountPiasters: total });
        return this.returnResult(doc, number, rows.map(r => ({ saleLineId: r.line.id, itemId: r.line.itemId, name: r.line.item.name + (r.line.unitName ? ` (${r.line.unitName})` : ''), qty: r.qty, amountPiasters: r.amount, isWeight: r.line.item.unitType === 'WEIGHT' })), allBack ? 'RETURNED' : 'PARTIALLY_RETURNED');
      });
      // the office hears about the return at once, not on the queue's next turn
      this.kayan.nudge();
      return out;
    } catch (e: any) {
      if (key && e?.code === 'P2002') {
        const prev = await this.db.saleReturn.findUnique({ where: { activityId_clientKey: { activityId: act(), clientKey: key } }, include: { lines: true, sale: true } });
        if (prev && prev.userId === userId) return this.returnResult(prev, prev.sale.number);
      }
      throw e;
    }
  }

  private returnResult(d: any, saleNumber: number, lines?: any[], status?: string) {
    return { id: d.id, returnNumber: d.number, number: saleNumber, at: d.at, reason: d.reason, damaged: d.damaged, status,
      refundPiasters: d.refundTotalPiasters, refundCashPiasters: d.refundCashPiasters, refundCardPiasters: d.refundCardPiasters,
      refundWalletPiasters: d.refundWalletPiasters, refundInstapayPiasters: d.refundInstapayPiasters,
      lines: lines ?? d.lines.map((l: any) => ({ saleLineId: l.saleLineId, itemId: l.itemId, qty: l.qty, amountPiasters: l.amountPiasters })) };
  }

  /**
   * Void a posted receipt: the goods come back to stock, the money leaves the open shift's drawer,
   * any unpaid customer balance is cancelled, and the receipt leaves every sales and profit report.
   * Only a receipt with no returns can be voided; a fully returned receipt stays as it is.
   */
  async void(userId: number, number: number, reason?: string) {
    const r = (reason ?? '').trim();
    if (!r || r.length > 100) fail('سبب الإلغاء فاضي.', 'اكتب سبب الإلغاء (حتى 100 حرف).');
    const shift = await this.db.shift.findFirst({ where: { userId, closedAt: null } });
    if (!shift) fail('مفيش وردية مفتوحة.', 'افتح وردية الأول علشان فلوس الفاتورة تطلع من الدرج.');
    return this.db.$transaction(async tx => {
      await tx.$queryRaw`SELECT id FROM "Sale" WHERE number = ${number} AND "activityId" = ${act()} FOR UPDATE`;
      const s = await tx.sale.findUnique({ where: { activityId_number: { activityId: act(), number } }, include: { lines: true } });
      if (!s) fail('رقم الفاتورة مش موجود.', 'راجع الرقم المكتوب على الإيصال.', 404);
      if (s!.status === 'VOID') fail('الفاتورة دي ملغاة قبل كده.', 'مفيش حاجة تانية تتعمل.');
      if (s!.status !== 'POSTED') fail('الفاتورة دي ليها مرتجع، ومينفعش إلغاءها.', 'كمل بمرتجع عادي للباقي.');
      for (const l of [...s!.lines].sort((a, b) => a.itemId - b.itemId))
        await this.stock.returnFromSale(tx, l.itemId, l.qty * l.unitFactor, l.unitCostPiasters / l.unitFactor, userId, `إلغاء فاتورة ${number}`, s!.id);
      const done = await tx.sale.update({ where: { id: s!.id }, data: {
        status: 'VOID', voidReason: r, voidedAt: new Date(), voidById: userId,
        creditPiasters: 0, returnedAt: new Date(), returnShiftId: shift!.id,
        refundCashPiasters: s!.cashPiasters - s!.changePiasters, refundCardPiasters: s!.cardPiasters,
        refundWalletPiasters: s!.walletPiasters, refundInstapayPiasters: s!.instapayPiasters } });
      await audit(tx, { userId, action: 'sale_void', ref: String(number), detail: r, amountPiasters: s!.totalPiasters });
      return done;
    });
  }

  /** Search old receipts: by number, item, customer, amount or date range (for the invoices screen). */
  async list(q: { from?: Date; to?: Date; number?: number; itemId?: number; customer?: string; amountPiasters?: number; limit?: number }) {
    return this.db.sale.findMany({
      where: {
        ...(q.from || q.to ? { at: { ...(q.from ? { gte: q.from } : {}), ...(q.to ? { lt: q.to } : {}) } } : {}),
        ...(q.number ? { number: q.number } : {}),
        ...(q.itemId ? { lines: { some: { itemId: q.itemId } } } : {}),
        ...(q.customer ? { party: { name: { contains: q.customer, mode: 'insensitive' } } } : {}),
        ...(q.amountPiasters ? { totalPiasters: q.amountPiasters } : {}),
      },
      orderBy: { number: 'desc' }, take: Math.min(Math.max(q.limit ?? 50, 1), 200),
      select: { number: true, at: true, totalPiasters: true, status: true, creditPiasters: true,
        user: { select: { fullName: true } }, party: { select: { name: true } }, lines: { select: { item: { select: { name: true } }, qty: true } } },
    }).then(rows => rows.map(r => ({ ...r, lineCount: r.lines.length, customer: r.party, // the screen reads `customer`
      itemNames: [...new Set(r.lines.map(l => l.item.name))].slice(0, 3).join('، ') + (r.lines.length > 3 ? '…' : '') })));
  }

  /** A receipt with what is still returnable per line (for the returns screen and reprint). */
  async byNumber(number: number) {
    const s = await this.db.sale.findUnique({ where: { activityId_number: { activityId: act(), number } }, include: { brand: true, lines: { include: { item: true, priceEditedBy: { select: { fullName: true } } }, orderBy: { id: 'asc' } }, user: { select: { fullName: true } }, party: { select: { name: true } }, returns: { include: { lines: true } } } });
    if (!s) return null;
    const back = new Map<number, number>();
    for (const r of s.returns) for (const l of r.lines) back.set(l.saleLineId, (back.get(l.saleLineId) ?? 0) + l.qty);
    const { returns, passwordHash, brand, ...rest } = s as any;
    // البراند اللي الفاتورة اتطبعت بيه وقت الإصدار. فاتورة قديمة (قبل الميزة) مالهاش إصدار، فبترجع
    // لاسم ولوجو المحل العامّين — ومش بنفترض إننا عارفين اللوجو اللي كانت عليه.
    let brandOut = brand ? { name: brand.name as string, logo: brand.logo as string | null, source: 'INVOICE' } : null;
    if (!brandOut) {
      const g = await this.db.setting.findMany({ where: { key: { in: ['shopName', 'shopLogo'] } } });
      const m = new Map(g.map(r => [r.key, r.value]));
      brandOut = { name: m.get('shopName') ?? '', logo: m.get('shopLogo') ?? null, source: 'SHOP' };
    }
    // paidPiasters = what the customer actually paid toward the bill (the invoice screen and the receipt read it)
    return { ...rest, brand: brandOut, paidPiasters: s.totalPiasters - s.creditPiasters, customer: rest.party, returnCount: returns.length, lines: s.lines.map(l => ({ ...l, priceEditedBy: l.priceEditedBy?.fullName ?? null, returnedQty: back.get(l.id) ?? 0 })) };
  }

  /**
   * One shop day of receipts, newest sale first, for the returns screen: the
   * cashier picks the receipt instead of typing its number. The order is the
   * invoice number itself - eight digits, numeric, so the newest sale is always
   * the first row - and never the amount or a name.
   */
  async forReturn(date?: string, number?: number) {
    const day = /^\d{4}-\d{2}-\d{2}$/.test(String(date ?? '')) ? String(date) : businessDate(new Date());
    // The day is Cairo's day, so its 24 hours are Cairo's 24 hours even when the server's clock is set elsewhere.
    const { start, end } = businessDayWindow(day);
    if (isNaN(start.getTime())) fail('التاريخ غير صحيح.', 'اختار اليوم من التقويم.');
    const rows = await this.db.sale.findMany({
      where: { activityId: act(), at: { gte: start, lt: end }, status: { not: 'VOID' }, ...(number ? { number } : {}) },
      orderBy: { number: 'desc' },
      take: 200,
      select: {
        number: true, at: true, totalPiasters: true, creditPiasters: true,
        _count: { select: { lines: true, returns: true } },
        lines: { select: { id: true, qty: true, item: { select: { unitType: true } } } },
      },
    });
    // What is still returnable on each receipt, so a receipt the customer already brought back in full never looks
    // like one waiting for a return. Only returns that were saved count: a line the cashier picked and did not save
    // changes nothing here.
    const ids = rows.flatMap((r) => r.lines.map((l) => l.id));
    const back = new Map<number, number>();
    if (ids.length) {
      const sums = await this.db.saleReturnLine.groupBy({ by: ['saleLineId'], where: { activityId: act(), saleLineId: { in: ids } }, _sum: { qty: true } });
      for (const s of sums) back.set(s.saleLineId, s._sum.qty ?? 0);
    }
    return rows.map((r) => {
      let remainingQty = 0;
      for (const l of r.lines) {
        const left = l.qty - (back.get(l.id) ?? 0);
        // A scale cannot weigh the last gram: a remainder the customer cannot hand back counts as nothing, so
        // 2.5000 - 1.0000 - 1.4999 is a receipt that is fully returned, not one with 0.001 left on it.
        const slack = l.item?.unitType === 'WEIGHT' ? 1 : 0;
        if (left > slack) remainingQty += left;
      }
      return {
        number: r.number, at: r.at, totalPiasters: r.totalPiasters, creditPiasters: r.creditPiasters,
        lineCount: r._count.lines, returned: r._count.returns > 0,
        remainingQty, fullyReturned: remainingQty === 0,
      };
    });
  }

  /** Newest receipts (for reprint by owner or manager), or the cashier's own last receipt. */
  recent(limit = 30) {
    return this.db.sale.findMany({ orderBy: { number: 'desc' }, take: Math.min(Math.max(limit, 1), 100), select: { number: true, at: true, totalPiasters: true, status: true, user: { select: { fullName: true } } } });
  }
  async lastOf(userId: number) {
    const s = await this.db.sale.findFirst({ where: { userId }, orderBy: { number: 'desc' }, select: { number: true } });
    return s ? this.byNumber(s.number) : null;
  }
}
