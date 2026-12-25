import { Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { activityId as act } from '../common/activity-context';
import { StockService } from '../stock/stock.service';
import { fail } from '../common/errors';
import { marginSettings, repriceAfterCost } from '../common/reprice';
import { autoPrice } from '../common/pricing';
import { lineAmount } from '../common/money';
import { AccountsService } from '../accounts/accounts.service';

export type PaySource = 'DRAWER' | 'OUTSIDE' | 'CREDIT' | 'ACCOUNT';
export interface PurchaseInput {
  supplierId?: number;
  note?: string;
  paidPiasters?: number;
  paySource?: PaySource; // where the paid money came from; omitted = OUTSIDE when something is paid, CREDIT when nothing is
  paidFromAccountId?: number; // الخزنة أو البنك اللي اتدفعت منه (مع paySource = ACCOUNT)
  supplierInvoiceNo?: string; // the paper invoice's own number
  dueDate?: string; // yyyy-mm-dd, when the rest is due
  chargesPiasters?: number; // freight or other charges added to the invoice
  chargesLabel?: string;
  lines: { itemId: number; qty: number; costPiasters: number; lineDiscountPiasters?: number }[];
}

const pad8 = (n: number) => String(n).padStart(8, '0');

@Injectable()
export class PurchasesService {
  constructor(private db: PrismaService, private stock: StockService, private accounts: AccountsService) {}

  /** Gapless number per counter name, serialised by a row lock. */
  private async nextNumber(tx: any, name: string) {
    await tx.$executeRaw`INSERT INTO "Counter" (name, value) VALUES (${name}, 0) ON CONFLICT (name) DO NOTHING`;
    const c = await tx.$queryRaw<{ value: number }[]>`UPDATE "Counter" SET value = value + 1 WHERE name = ${name} RETURNING value`;
    return c[0].value;
  }

  /**
   * What one unit (one kg for weighed items) really cost: the line's amount after its own discount, plus its share of the
   * invoice charges (freight...) in proportion to the line amounts. A fraction of a piaster is kept; rounding happens once, in the average.
   */
  private landedUnit(lines: { amountPiasters: number; qty: number; item: { unitType: string } }[], charges: number, l: { amountPiasters: number; qty: number; item: { unitType: string } }) {
    const sum = lines.reduce((a, x) => a + x.amountPiasters, 0);
    const share = charges > 0 ? (sum > 0 ? (charges * l.amountPiasters) / sum : charges / lines.length) : 0;
    return ((l.amountPiasters + share) * (l.item.unitType === 'WEIGHT' ? 1000 : 1)) / l.qty;
  }

  /** Weighted average cost: the new lot mixes with what is on the shelf. [costPiasters] is the landed unit cost (may carry a fraction). */
  private async receiveWithCost(tx: any, item: { id: number; name: string; stock: number; costPiasters: number }, qty: number, costPiasters: number, userId: number, note: string) {
    const rows = await tx.$queryRaw<{ stock: number; costPiasters: number }[]>`SELECT stock, "costPiasters" FROM "Item" WHERE id = ${item.id} AND "activityId" = ${act()} FOR UPDATE`;
    const cur = rows[0];
    const newCost = cur.stock + qty > 0 ? Math.round((cur.stock * cur.costPiasters + qty * costPiasters) / (cur.stock + qty)) : costPiasters;
    await this.stock.move(tx, item.id, 'PURCHASE', qty, userId, note);
    await tx.item.update({ where: { id: item.id }, data: { costPiasters: newCost } });
    // إعادة تسعير البيع على التكلفة الجديدة (للأصناف اللي سعرها محسوب من النسبة بس)
    await repriceAfterCost(tx, item.id, userId, note, await marginSettings(tx));
  }

  /** A purchase return (or void) takes the units out at the cost they came in with, and the average is recalculated from what remains. */
  private async returnWithCost(tx: any, item: { id: number; name: string }, qty: number, lineCost: number, userId: number, note: string) {
    const rows = await tx.$queryRaw<{ stock: number; costPiasters: number }[]>`SELECT stock, "costPiasters" FROM "Item" WHERE id = ${item.id} AND "activityId" = ${act()} FOR UPDATE`;
    const cur = rows[0];
    if (cur.stock < qty) fail(`مخزون «${item.name}» (${cur.stock}) أقل من كمية المرتجع (${qty}).`, 'البضاعة اتباعت. سجّل المرتجع بالكمية اللي لسه موجودة بس.');
    const after = cur.stock - qty, value = cur.stock * cur.costPiasters - qty * lineCost;
    if (after > 0 && value < 0) fail(`المرتجع ده هيخلّي قيمة مخزون «${item.name}» بالسالب.`, 'راجع تكلفة سطر الفاتورة، أو صحّح متوسط التكلفة من شاشة الأصناف الأول.');
    await this.stock.move(tx, item.id, 'PURCHASE_RETURN', -qty, userId, note);
    if (after > 0) await tx.item.update({ where: { id: item.id }, data: { costPiasters: Math.round(value / after) } });
  }


  /** قبل الحفظ: كم صنف سعر بيعه هيتغير تلقائيًا بعد الاستلام (ملخص قصير للشاشة، مش قايمة طويلة).
   *  نفس حساب الاستلام بالظبط: التكلفة الواصلة (بعد توزيع المصاريف) ثم السعر من النسبة. */
  async pricePreview(input: PurchaseInput) {
    const ids = [...new Set((input.lines ?? []).map(l => l.itemId))];
    if (!ids.length) return { count: 0, changes: [] };
    const items = await this.db.item.findMany({ where: { id: { in: ids }, active: true },
      select: { id: true, name: true, priceSource: true, pricePiasters: true, wholesalePricePiasters: true, marginSalePct: true, marginWholesalePct: true, unitType: true } });
    const byId = new Map(items.map(i => [i.id, i]));
    const settings = await marginSettings(this.db);
    const lines = (input.lines ?? []).flatMap(l => {
      const it = byId.get(l.itemId);
      if (!it || !Number.isInteger(l.qty) || l.qty <= 0 || !Number.isInteger(l.costPiasters)) return [];
      return [{ itemId: it.id, item: it, qty: l.qty, unitCostPiasters: l.costPiasters,
        amountPiasters: lineAmount(it.unitType, l.costPiasters, l.qty) - (l.lineDiscountPiasters ?? 0) }];
    });
    const charges = input.chargesPiasters ?? 0;
    const changes: { itemId: number; name: string; oldPricePiasters: number; newPricePiasters: number }[] = [];
    for (const l of lines) {
      const it = byId.get(l.itemId)!;
      const landed = Math.round(this.landedUnit(lines, charges, l));
      const rows = await this.db.$queryRaw<{ stock: number; costPiasters: number }[]>`SELECT stock, "costPiasters" FROM "Item" WHERE id = ${it.id}`;
      const cur = rows[0];
      if (!cur) continue;
      const newCost = cur.stock + l.qty > 0 ? Math.round((cur.stock * cur.costPiasters + l.qty * landed) / (cur.stock + l.qty)) : landed;
      const next = autoPrice(it, newCost, settings);
      if (next && next.salePiasters !== it.pricePiasters) changes.push({ itemId: it.id, name: it.name, oldPricePiasters: it.pricePiasters, newPricePiasters: next.salePiasters });
    }
    return { count: changes.length, changes };
  }

  /** Purchase invoice: one or more items, raises stock, weighted-average cost, the unpaid rest goes on the supplier's account. */
  async create(userId: number, input: PurchaseInput) {
    if (!input.lines?.length) fail('فاتورة الشراء فاضية.', 'أضف صنف واحد على الأقل.');
    if (input.lines.length > 200) fail('عدد الأصناف في الفاتورة كبير.', 'قسّمها على فاتورتين.');
    return this.db.$transaction(async tx => {
      const ids = [...new Set(input.lines.map(l => l.itemId))].sort((a, b) => a - b);
      const items = await tx.item.findMany({ where: { id: { in: ids }, active: true } });
      const byId = new Map(items.map(i => [i.id, i]));
      const seen = new Set<number>();
      const lines = input.lines.map(l => {
        const it = byId.get(l.itemId);
        if (!it) fail('صنف في الفاتورة مش موجود أو متوقف.', 'احذفه من الفاتورة وجرّب تاني.');
        if (seen.has(l.itemId)) fail(`صنف «${it!.name}» مكتوب مرتين.`, 'اجمع الكمية في سطر واحد.');
        seen.add(l.itemId);
        if (!Number.isInteger(l.qty) || l.qty <= 0) fail(`كمية «${it!.name}» غير صحيحة.`, it!.unitType === 'WEIGHT' ? 'اكتب الوزن بالجرام (رقم صحيح أكبر من صفر).' : 'اكتب عدد صحيح أكبر من صفر.');
        if (!Number.isInteger(l.costPiasters) || l.costPiasters < 0) fail(`تكلفة «${it!.name}» غير صحيحة.`, it!.unitType === 'WEIGHT' ? 'اكتب تكلفة الكيلو بالأرقام (صفر أو أكبر).' : 'اكتب تكلفة القطعة بالأرقام (صفر أو أكبر).');
        const gross = lineAmount(it!.unitType, l.costPiasters, l.qty), disc = l.lineDiscountPiasters ?? 0;
        if (!Number.isInteger(disc) || disc < 0) fail(`خصم سطر «${it!.name}» غير صحيح.`, 'اكتب الخصم بالأرقام (صفر أو أكبر).');
        if (disc > gross) fail(`خصم سطر «${it!.name}» أكبر من قيمته (${gross / 100}).`, 'قلّل الخصم لحد قيمة السطر.');
        return { itemId: it!.id, qty: l.qty, unitCostPiasters: l.costPiasters, amountPiasters: gross - disc, lineDiscountPiasters: disc, item: it! };
      });
      const charges = input.chargesPiasters ?? 0;
      if (!Number.isInteger(charges) || charges < 0 || charges > 100_000_000) fail('المصاريف المضافة غير صحيحة.', 'اكتب مبلغ المصاريف بالأرقام (صفر أو أكبر)، أو سيبها فاضية.');
      const chargesLabel = (input.chargesLabel ?? '').trim().slice(0, 40) || (charges > 0 ? 'مصاريف نقل' : null);
      const supplierInvoiceNo = (input.supplierInvoiceNo ?? '').trim().slice(0, 40) || null;
      let dueDate: Date | null = null;
      if (input.dueDate) {
        if (!/^\d{4}-\d{2}-\d{2}$/.test(input.dueDate)) fail('تاريخ الاستحقاق غير صحيح.', 'اختار التاريخ من التقويم.');
        dueDate = new Date(`${input.dueDate}T12:00:00`);
        if (isNaN(dueDate.getTime())) fail('تاريخ الاستحقاق غير صحيح.', 'اختار التاريخ من التقويم.');
      }
      const total = lines.reduce((a, l) => a + l.amountPiasters, 0) + charges;
      const fromAccount = input.paidFromAccountId != null ? Number(input.paidFromAccountId) : null;
      const src: PaySource = fromAccount ? 'ACCOUNT'
        : input.paySource === 'DRAWER' || input.paySource === 'CREDIT' ? input.paySource
        : input.paySource === 'OUTSIDE' ? 'OUTSIDE'
        // a shop types the goods first and the money later: an empty paid amount is a full credit (آجل),
        // and only a number the user wrote makes it cash. An explicit source still wins.
        : (input.paidPiasters ?? 0) > 0 ? 'OUTSIDE' : 'CREDIT';
      if (src === 'CREDIT' && (input.paidPiasters ?? 0) > 0) fail('اخترت آجل ومع كده كتبت مبلغ مدفوع.', 'خلي المدفوع فاضي (صفر)، أو غيّر المصدر لـ«من الدرج» أو «من برّه الدرج» أو حساب من الخزنة/البنك.');
      const paid = src === 'CREDIT' ? 0 : (input.paidPiasters ?? total);
      if (!Number.isInteger(paid) || paid < 0 || paid > total) fail('المدفوع غير صحيح.', 'المدفوع من صفر لحد إجمالي الفاتورة. الباقي بينزل على حساب المورد.');
      const credit = total - paid;
      let shiftId: number | undefined;
      if (src === 'DRAWER' && paid > 0) {
        const sh = await tx.shift.findFirst({ where: { userId, closedAt: null } });
        if (!sh) fail('مفيش وردية مفتوحة عشان نخصم من درجها.', 'افتح وردية الأول، أو اختار «من برّه الدرج أو بنك».');
        shiftId = sh!.id;
      }
      let supplierId: number | undefined;
      if (input.supplierId !== undefined && input.supplierId !== null) {
        const p = await tx.party.findUnique({ where: { id: input.supplierId } });
        if (!p || p.kind !== 'SUPPLIER' || !p.active) fail('المورد ده مش موجود.', 'اختار مورد من القايمة أو أضفه من شاشة الحسابات.', 404);
        supplierId = p!.id;
      }
      if (credit > 0 && !supplierId) fail(`فيه باقي ${credit / 100} من غير مورد.`, 'اختار المورد علشان الباقي ينزل على حسابه، أو اكتب المدفوع كامل.');
      const note = (input.note ?? '').trim().slice(0, 200) || null;
      const number = await this.nextNumber(tx, `purchase:${act()}`);
      const purchase = await tx.purchase.create({ data: { activityId: act(), 
        number, supplierId: supplierId ?? null, userId, totalPiasters: total, paidPiasters: paid, creditPiasters: credit, paySource: src,
        paidFromAccountId: src === 'ACCOUNT' ? fromAccount : null, shiftId: shiftId ?? null, note,
        supplierInvoiceNo, dueDate, chargesPiasters: charges, chargesLabel,
        lines: { create: lines.map(({ item, ...rest }) => rest) } }, include: { lines: { include: { item: { select: { name: true, unitType: true } } } } } });
      // مدفوعة من الخزنة أو البنك: المبلغ ينزل من رصيد الحساب جوه نفس المعاملة،
      // ولو الرصيد مش كفاية الفاتورة كلها بتترجع (مافيش بضاعة ولا فلوس اتسجلت)
      if (src === 'ACCOUNT' && fromAccount && paid > 0)
        await this.accounts.draw(tx, fromAccount, paid, `فاتورة شراء ${pad8(number)}`, 'PURCHASE', purchase.id, userId);
      for (const l of [...lines].sort((a, b) => a.itemId - b.itemId))
        await this.receiveWithCost(tx, l.item, l.qty, this.landedUnit(lines, charges, l), userId, `فاتورة شراء ${pad8(number)}`);
      // أول مورد يتشرى منه صنف بيبقى «المورد المعتاد» له (لو لسه ملوش مورد)
      if (supplierId) await tx.item.updateMany({ where: { id: { in: ids }, supplierId: null }, data: { supplierId } });
      await tx.stockAlert.updateMany({ where: { itemId: { in: ids }, resolvedAt: null }, data: { resolvedAt: new Date(), how: 'PURCHASE', purchaseId: purchase.id } });
      if (credit > 0)
        await tx.partyEntry.create({ data: { activityId: act(),  partyId: supplierId!, at: new Date(), kind: 'PURCHASE', amountPiasters: credit, note: `فاتورة شراء ${pad8(number)}`, userId } });
      // تنبيه الهامش: لو التكلفة الجديدة خلّت هامش سعر البيع الحالي أقل من الحد اللي صاحب المحل حطه (المفتاح فيه margin فبيتشال عن اللي ملوش صلاحية التكلفة)
      const minRow = await tx.setting.findUnique({ where: { key: 'minMarginPct' } });
      const minPct = Number(minRow?.value ?? '10');
      const marginHints: { itemId: number; name: string; pricePiasters: number; costPiasters: number; marginPct: number; suggestedPricePiasters: number }[] = [];
      if (minPct > 0) {
        const now = await tx.item.findMany({ where: { id: { in: ids } } });
        for (const it of now) {
          if (it.pricePiasters <= 0) continue;
          const m = ((it.pricePiasters - it.costPiasters) / it.pricePiasters) * 100;
          if (m < minPct) marginHints.push({ itemId: it.id, name: it.name, pricePiasters: it.pricePiasters, costPiasters: it.costPiasters, marginPct: Math.round(m * 10) / 10, suggestedPricePiasters: Math.ceil(it.costPiasters / (1 - minPct / 100) / 50) * 50 });
        }
      }
      return { ...purchase, marginHints };
    });
  }

  /** Purchase return: goods go back to the supplier, stock and his account go down. Without lines, everything still returnable comes back. */
  async returnPurchase(userId: number, number: number, input: { lines?: { purchaseLineId: number; qty: number }[]; reason?: string } = {}) {
    const reason = (input.reason ?? '').trim() || 'أخرى';
    if (reason.length > 100) fail('سبب المرتجع طويل.', 'اكتب سبب أقصر من 100 حرف.');
    return this.db.$transaction(async tx => {
      await tx.$queryRaw`SELECT id FROM "Purchase" WHERE number = ${number} AND "activityId" = ${act()} FOR UPDATE`;
      const p = await tx.purchase.findUnique({ where: { activityId_number: { activityId: act(), number } }, include: { lines: { include: { item: true }, orderBy: { id: 'asc' } }, returns: { include: { lines: true } } } });
      if (!p) fail('رقم فاتورة الشراء مش موجود.', 'راجع الرقم من شاشة فواتير الشراء.', 404);
      if (p!.status === 'VOID') fail('الفاتورة دي ملغاة.', 'الفاتورة الملغاة ميتعملهاش مرتجع.');
      if (p!.status === 'RETURNED') fail('الفاتورة دي اترجعت كلها قبل كده.', 'مفيش حاجة تانية تتعمل.');
      const doneQty = new Map<number, number>(), doneAmt = new Map<number, number>();
      for (const r of p!.returns) for (const l of r.lines) {
        doneQty.set(l.purchaseLineId, (doneQty.get(l.purchaseLineId) ?? 0) + l.qty);
        doneAmt.set(l.purchaseLineId, (doneAmt.get(l.purchaseLineId) ?? 0) + l.amountPiasters);
      }
      const wanted = input.lines?.length ? input.lines
        : p!.lines.map(l => ({ purchaseLineId: l.id, qty: l.qty - (doneQty.get(l.id) ?? 0) })).filter(x => x.qty > 0);
      if (!wanted.length) fail('الفاتورة دي اترجعت كلها قبل كده.', 'مفيش حاجة تانية تتعمل.');
      const seen = new Set<number>();
      const rows = wanted.map(w => {
        const l = p!.lines.find(x => x.id === w.purchaseLineId);
        if (!l || seen.has(w.purchaseLineId)) fail('صنف المرتجع مش من الفاتورة دي.', 'اختار أصناف من نفس الفاتورة بس، وكل صنف مرة واحدة.');
        seen.add(w.purchaseLineId);
        const remaining = l!.qty - (doneQty.get(l!.id) ?? 0);
        if (!Number.isInteger(w.qty) || w.qty <= 0) fail(`كمية مرتجع «${l!.item.name}» غير صحيحة.`, 'اكتب كمية أكبر من صفر.');
        if (w.qty > remaining) fail(`كمية مرتجع «${l!.item.name}» أكبر من المتبقي (${remaining}).`, 'قلّل الكمية. اللي اترجع قبل كده مش بيرجع تاني.');
        const paidBack = doneAmt.get(l!.id) ?? 0;
        const amount = w.qty === remaining ? l!.amountPiasters - paidBack : Math.round((l!.amountPiasters * w.qty) / l!.qty);
        return { line: l!, qty: w.qty, amount: Math.max(0, amount) };
      });
      const total = rows.reduce((a, r) => a + r.amount, 0);
      const retNumber = await this.nextNumber(tx, `purchase_return:${act()}`);
      const doc = await tx.purchaseReturn.create({ data: { activityId: act(), 
        number: retNumber, purchaseId: p!.id, userId, reason, refundTotalPiasters: total,
        lines: { create: rows.map(r => ({ purchaseLineId: r.line.id, itemId: r.line.itemId, qty: r.qty, amountPiasters: r.amount })) } }, include: { lines: true } });
      for (const r of [...rows].sort((a, b) => a.line.itemId - b.line.itemId))
        await this.returnWithCost(tx, r.line.item, r.qty, this.landedUnit(p!.lines, p!.chargesPiasters, r.line), userId, `مرتجع شراء فاتورة ${pad8(number)}`);
      if (p!.supplierId)
        await tx.partyEntry.create({ data: { activityId: act(),  partyId: p!.supplierId, at: new Date(), kind: 'PURCHASE_RETURN', amountPiasters: total, note: `مرتجع شراء فاتورة ${pad8(number)}`, userId } });
      const allBack = p!.lines.every(l => (doneQty.get(l.id) ?? 0) + (rows.find(r => r.line.id === l.id)?.qty ?? 0) === l.qty);
      await tx.purchase.update({ where: { id: p!.id }, data: { status: allBack ? 'RETURNED' : 'PARTIALLY_RETURNED' } });
      return { id: doc.id, returnNumber: doc.number, number, at: doc.at, reason: doc.reason, status: allBack ? 'RETURNED' : 'PARTIALLY_RETURNED',
        refundPiasters: doc.refundTotalPiasters,
        lines: rows.map(r => ({ purchaseLineId: r.line.id, itemId: r.line.itemId, name: r.line.item.name, qty: r.qty, amountPiasters: r.amount, isWeight: r.line.item.unitType === 'WEIGHT' })) };
    });
  }

  /** Void a purchase invoice: stock goes back out and the supplier account entry is cancelled. Only before any return. */
  async void(userId: number, number: number, reason?: string) {
    const r = (reason ?? '').trim();
    if (!r || r.length > 100) fail('سبب الإلغاء فاضي.', 'اكتب سبب الإلغاء (حتى 100 حرف).');
    return this.db.$transaction(async tx => {
      await tx.$queryRaw`SELECT id FROM "Purchase" WHERE number = ${number} AND "activityId" = ${act()} FOR UPDATE`;
      const p = await tx.purchase.findUnique({ where: { activityId_number: { activityId: act(), number } }, include: { lines: { include: { item: true } } } });
      if (!p) fail('رقم فاتورة الشراء مش موجود.', 'راجع الرقم من شاشة فواتير الشراء.', 404);
      if (p!.status === 'VOID') fail('الفاتورة دي ملغاة قبل كده.', 'مفيش حاجة تانية تتعمل.');
      if (p!.status !== 'POSTED') fail('الفاتورة دي ليها مرتجع، ومينفعش إلغاءها.', 'كمل بمرتجع شراء عادي للباقي.');
      if (p!.paySource === 'DRAWER' && p!.paidPiasters > 0) {
        const sh = p!.shiftId != null ? await tx.shift.findUnique({ where: { id: p!.shiftId } }) : null;
        if (sh == null || sh!.closedAt != null) fail('الفاتورة دي اتدفعت من درج وردية اتقفلت، ومينفعش إلغاءها.', 'سجّل مرتجع شراء عادي، واستلم الفلوس من المورد برّه الدرج.');
      }
      for (const l of p!.lines)
        if (l.item.stock < l.qty) fail(`مينفعش إلغاء الفاتورة: «${l.item.name}» اتباع منه (الرصيد ${l.item.stock} والفاتورة ${l.qty}).`, 'سجّل مرتجع شراء بالكمية اللي لسه متباعش بدل الإلغاء.');
      for (const l of [...p!.lines].sort((a, b) => a.itemId - b.itemId))
        await this.returnWithCost(tx, l.item, l.qty, this.landedUnit(p!.lines, p!.chargesPiasters, l), userId, `إلغاء فاتورة شراء ${pad8(number)}`);
      // اتلغت: اللي اتدفع منها بيرجع لنفس الحساب اللي اتدفعت منه
      if (p!.paySource === 'ACCOUNT' && p!.paidFromAccountId != null && p!.paidPiasters > 0)
        await this.accounts.deposit(tx, p!.paidFromAccountId, p!.paidPiasters, `إلغاء فاتورة شراء ${pad8(number)}`, 'PURCHASE', p!.id, userId);
      if (p!.supplierId && p!.creditPiasters > 0)
        await tx.partyEntry.create({ data: { activityId: act(),  partyId: p!.supplierId, at: new Date(), kind: 'PURCHASE_RETURN', amountPiasters: p!.creditPiasters, note: `إلغاء فاتورة شراء ${pad8(number)}`, userId } });
      return tx.purchase.update({ where: { id: p!.id }, data: { status: 'VOID', voidReason: r, voidedAt: new Date(), voidById: userId } });
    });
  }

  /** A purchase invoice with what is still returnable per line. */
  async byNumber(number: number) {
    const p = await this.db.purchase.findUnique({ where: { activityId_number: { activityId: act(), number } }, include: { lines: { include: { item: true }, orderBy: { id: 'asc' } }, supplier: { select: { name: true } }, returns: { include: { lines: true } } } });
    if (!p) return null;
    const back = new Map<number, number>();
    for (const r of p.returns) for (const l of r.lines) back.set(l.purchaseLineId, (back.get(l.purchaseLineId) ?? 0) + l.qty);
    const { returns, ...rest } = p;
    return { ...rest, returnCount: returns.length, lines: p.lines.map(l => ({ ...l, returnedQty: back.get(l.id) ?? 0 })) };
  }

  /** Search purchase invoices: by number, item, supplier or date range. */
  async list(q: { from?: Date; to?: Date; number?: number; itemId?: number; supplierId?: number; limit?: number }) {
    return this.db.purchase.findMany({
      where: {
        ...(q.from || q.to ? { at: { ...(q.from ? { gte: q.from } : {}), ...(q.to ? { lt: q.to } : {}) } } : {}),
        ...(q.number ? { number: q.number } : {}),
        ...(q.supplierId ? { supplierId: q.supplierId } : {}),
        ...(q.itemId ? { lines: { some: { itemId: q.itemId } } } : {}),
      },
      orderBy: { number: 'desc' }, take: Math.min(Math.max(q.limit ?? 50, 1), 200),
      select: { number: true, at: true, totalPiasters: true, paidPiasters: true, creditPiasters: true, status: true, note: true,
        supplier: { select: { name: true } }, lines: { select: { item: { select: { name: true } }, qty: true } } },
    }).then(rows => rows.map(r => ({ ...r, lineCount: r.lines.length,
      itemNames: [...new Set(r.lines.map(l => l.item.name))].slice(0, 3).join('، ') + (r.lines.length > 3 ? '…' : '') })));
  }
}
