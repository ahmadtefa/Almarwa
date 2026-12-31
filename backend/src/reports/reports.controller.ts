import { Controller, Get, Query } from '@nestjs/common';
import { activityId as act } from '../common/activity-context';
import { PrismaService } from '../prisma.service';
import { Need } from '../auth/guard';
import { fail } from '../common/errors';
import { lineAmount } from '../common/money';
import { ShiftsService } from '../shifts/shifts.service';

const pad = (n: number) => String(n).padStart(2, '0');
const dayKey = (d: Date) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
const costOf = (weight: boolean, cost: number, qty: number) => (weight ? Math.round((cost * qty) / 1000) : cost * qty);

/** from/to are shop-local dates (inclusive). Default: today. A year at most. */
function range(from?: string, to?: string) {
  const ok = (v?: string) => !v || /^\d{4}-\d{2}-\d{2}$/.test(v);
  if (!ok(from) || !ok(to)) fail('التاريخ غير صحيح.', 'اختار التاريخ من التقويم (سنة-شهر-يوم).');
  const f = from ?? dayKey(new Date()), t = to ?? f;
  const start = new Date(`${f}T00:00:00`), end = new Date(new Date(`${t}T00:00:00`).getTime() + 86400000);
  if (isNaN(start.getTime()) || isNaN(end.getTime())) fail('التاريخ غير صحيح.', 'اختار التاريخ من التقويم.');
  if (end <= start) fail('تاريخ البداية بعد تاريخ النهاية.', 'اختار «من» قبل «إلى».');
  if (end.getTime() - start.getTime() > 366 * 86400000) fail('الفترة أطول من سنة.', 'اختار فترة أقصر من سنة.');
  return { from: f, to: t, start, end };
}

@Controller('reports')
export class ReportsController {
  constructor(private db: PrismaService, private shiftsService: ShiftsService) {}

  private async load(q: { start: Date; end: Date }) {
    const sales = await this.db.sale.findMany({ where: { at: { gte: q.start, lt: q.end }, status: { not: 'VOID' } }, orderBy: { number: 'asc' },
      include: { lines: { include: { item: { select: { name: true, unitType: true } } } }, user: { select: { fullName: true } } } });
    const returns = await this.db.saleReturn.findMany({ where: { at: { gte: q.start, lt: q.end } }, orderBy: { number: 'asc' },
      include: { lines: { include: { saleLine: { include: { item: { select: { name: true, unitType: true } } } } } }, sale: { select: { number: true } }, },
    });
    return { sales, returns };
  }
  private saleCost = (s: any) => s.lines.reduce((a: number, l: any) => a + costOf(l.item.unitType === 'WEIGHT', l.unitCostPiasters, l.qty), 0);
  private returnCost = (r: any) => r.damaged ? 0 : r.lines.reduce((a: number, l: any) => a + costOf(l.saleLine.item.unitType === 'WEIGHT', l.saleLine.unitCostPiasters, l.qty), 0);

  /** Sales per day: count, sales, cash/card kept, discounts, returns, net and profit. */
  @Need('reports') @Get('by-day') async byDay(@Query('from') from?: string, @Query('to') to?: string) {
    const q = range(from, to);
    return { from: q.from, to: q.to, ...(await this.dayRows(q)) };
  }

  /** The single per-day calculation every screen shares, so numbers never disagree. */
  private async dayRows(q: { from: string; to: string; start: Date; end: Date }) {
    const { sales, returns } = await this.load(q);
    const days = new Map<string, any>();
    const row = (k: string) => { if (!days.has(k)) days.set(k, { day: k, count: 0, grossPiasters: 0, cashPiasters: 0, cardPiasters: 0, walletPiasters: 0, instapayPiasters: 0, discountPiasters: 0, returnsPiasters: 0, retailPiasters: 0, wholesalePiasters: 0, vatPiasters: 0, netPiasters: 0, profitPiasters: 0, expensesPiasters: 0, profitAfterExpensesPiasters: 0, collectCashPiasters: 0, collectCardPiasters: 0 }); return days.get(k); };
    for (const s of sales) {
      const r = row(dayKey(s.at));
      r.count++; r.grossPiasters += s.totalPiasters; r.cashPiasters += s.cashPiasters - s.changePiasters; r.cardPiasters += s.cardPiasters;
      r.walletPiasters += s.walletPiasters; r.instapayPiasters += s.instapayPiasters;
      // the tax inside the totals, at the rate each sale stored: zero for a shop that is not registered
      r.vatPiasters += s.vatPiasters ?? 0;
      r.discountPiasters += s.discountPiasters; r.profitPiasters += s.totalPiasters - this.saleCost(s);
      // retail and wholesale are classified per line, so a mixed invoice lands on both lines of the split
      for (const l of (s.lines ?? [])) {
        const net = lineAmount(l.item.unitType, l.unitPricePiasters, l.qty) - l.lineDiscountPiasters;
        if (l.priceList === 'WHOLESALE') r.wholesalePiasters += net; else r.retailPiasters += net;
      }
    }
    for (const x of returns) { const r = row(dayKey(x.at)); r.returnsPiasters += x.refundTotalPiasters; r.profitPiasters -= x.refundTotalPiasters - this.returnCost(x); }
    // تحصيل فلوس العملاء: كاش ولا كارت، يوم بيوم (الكارت عمره ما بيمس الدرج)
    const collects = await this.db.partyEntry.findMany({ where: { kind: 'PAYMENT', at: { gte: q.start, lt: q.end } }, select: { at: true, amountPiasters: true, method: true } });
    for (const c of collects) { const r = row(dayKey(c.at)); if (c.method === 'CARD') r.collectCardPiasters += c.amountPiasters; else r.collectCashPiasters += c.amountPiasters; }
    const exps = await this.db.expense.findMany({ where: { at: { gte: q.start, lt: q.end } } });
    for (const e of exps) row(dayKey(e.at)).expensesPiasters += e.amountPiasters;
    const rows = [...days.values()].sort((a, b) => a.day.localeCompare(b.day)).map(r => ({ ...r, netPiasters: r.grossPiasters - r.returnsPiasters, profitAfterExpensesPiasters: r.profitPiasters - r.expensesPiasters }));
    const sum = (k: string) => rows.reduce((a, r) => a + r[k], 0);
    return { rows, totals: { count: sum('count'), grossPiasters: sum('grossPiasters'), cashPiasters: sum('cashPiasters'), cardPiasters: sum('cardPiasters'), walletPiasters: sum('walletPiasters'), instapayPiasters: sum('instapayPiasters'),
      discountPiasters: sum('discountPiasters'), returnsPiasters: sum('returnsPiasters'), retailPiasters: sum('retailPiasters'), wholesalePiasters: sum('wholesalePiasters'), vatPiasters: sum('vatPiasters'), netPiasters: sum('netPiasters'), profitPiasters: sum('profitPiasters'), expensesPiasters: sum('expensesPiasters'), profitAfterExpensesPiasters: sum('profitAfterExpensesPiasters'),
      collectCashPiasters: sum('collectCashPiasters'), collectCardPiasters: sum('collectCardPiasters') } };
  }

  /**
   * Monthly profit and loss, day by day, on the exact by-day calculation.
   * Net sales (after returns) - cost of goods sold = gross profit; minus expenses (by category) = net profit.
   */
  @Need('reports') @Get('pnl') async pnl(@Query('month') month?: string) {
    const m = month ?? dayKey(new Date()).slice(0, 7);
    if (!/^\d{4}-\d{2}$/.test(m)) fail('الشهر غير صحيح.', 'اختار الشهر من القائمة (سنة-شهر).');
    const [y, mo] = m.split('-').map(Number);
    if (mo < 1 || mo > 12) fail('الشهر غير صحيح.', 'اختار الشهر من القائمة.');
    const last = new Date(y, mo, 0);
    const q = range(`${m}-01`, dayKey(last));
    const { rows, totals } = await this.dayRows(q);
    const exps = await this.db.expense.findMany({ where: { at: { gte: q.start, lt: q.end } }, include: { category: { select: { name: true } } } });
    const byCat = new Map<string, number>();
    for (const e of exps) byCat.set(e.category.name, (byCat.get(e.category.name) ?? 0) + e.amountPiasters);
    const cogs = totals.netPiasters - totals.profitPiasters;
    return { month: m, basis: 'الفترة على أساس تاريخ كل عملية زي ما اتسجلت، من غير تسوية استحقاق.', days: rows,
      expensesByCategory: [...byCat.entries()].map(([category, totalPiasters]) => ({ category, totalPiasters })).sort((a, b) => b.totalPiasters - a.totalPiasters),
      totals: { invoices: totals.count, grossPiasters: totals.grossPiasters, returnsPiasters: totals.returnsPiasters, netPiasters: totals.netPiasters,
        cogsPiasters: cogs, grossProfitPiasters: totals.profitPiasters, expensesPiasters: totals.expensesPiasters, netProfitPiasters: totals.profitAfterExpensesPiasters } };
  }

  /** Per product: quantity and value sold (before invoice-level discount), profit, and what came back. */
  @Need('reports') @Get('by-item') async byItem(@Query('from') from?: string, @Query('to') to?: string, @Query('itemId') itemId?: string, @Query('priceList') priceList?: string) {
    const q = range(from, to), { sales, returns } = await this.load(q);
    const only = itemId ? Number(itemId) : undefined;
    // جملة / قطاعي: a filter on the same per-line classification, so the wholesale business can be read on its own
    const list = priceList === 'WHOLESALE' ? 'WHOLESALE' : priceList === 'RETAIL' ? 'RETAIL' : undefined;
    const m = new Map<number, any>();
    const row = (id: number, name: string, weight: boolean) => { if (!m.has(id)) m.set(id, { itemId: id, name, isWeight: weight, qty: 0, totalPiasters: 0, profitPiasters: 0, returnedQty: 0, returnedPiasters: 0, wholesaleQty: 0, wholesalePiasters: 0 }); return m.get(id); };
    for (const s of sales) for (const l of s.lines) {
      if (only && l.itemId !== only) continue;
      if (list && (l.priceList ?? 'RETAIL') !== list) continue;
      const w = l.item.unitType === 'WEIGHT', net = lineAmount(l.item.unitType, l.unitPricePiasters, l.qty) - l.lineDiscountPiasters;
      const r = row(l.itemId, l.item.name, w); r.qty += l.qty * l.unitFactor; r.totalPiasters += net; r.profitPiasters += net - costOf(w, l.unitCostPiasters, l.qty);
      if (l.priceList === 'WHOLESALE') { r.wholesaleQty += l.qty * l.unitFactor; r.wholesalePiasters += net; }
    }
    for (const x of returns) for (const l of x.lines) {
      if (only && l.itemId !== only) continue;
      const r = row(l.itemId, l.saleLine.item.name, l.saleLine.item.unitType === 'WEIGHT'); r.returnedQty += l.qty * l.saleLine.unitFactor; r.returnedPiasters += l.amountPiasters;
    }
    return { from: q.from, to: q.to, priceList: list ?? 'ALL', rows: [...m.values()].sort((a, b) => b.totalPiasters - a.totalPiasters) };
  }

  /** Dead stock: active items with no sale in the period (best-selling is by-item, sorted by value). */
  @Need('reports') @Get('dead-stock') async deadStock(@Query('from') from?: string, @Query('to') to?: string) {
    const q = range(from, to);
    const sold = await this.db.saleLine.findMany({ where: { sale: { at: { gte: q.start, lt: q.end }, status: { not: 'VOID' } } }, select: { itemId: true } });
    const ids = [...new Set(sold.map(l => l.itemId))];
    const rows = await this.db.item.findMany({ where: { active: true, id: { notIn: ids.length ? ids : [0] } }, orderBy: { name: 'asc' },
      select: { id: true, name: true, stock: true, shelf: true, costPiasters: true } });
    return { from: q.from, to: q.to, rows };
  }

  @Need('reports') @Get('by-cashier') async byCashier(@Query('from') from?: string, @Query('to') to?: string) {
    const q = range(from, to), { sales, returns } = await this.load(q);
    const users = await this.db.user.findMany({ select: { id: true, fullName: true } });
    const name = new Map(users.map(u => [u.id, u.fullName]));
    const m = new Map<number, any>();
    const row = (id: number) => { if (!m.has(id)) m.set(id, { userId: id, name: name.get(id) ?? '-', count: 0, totalPiasters: 0, returnsCount: 0, returnsPiasters: 0 }); return m.get(id); };
    for (const s of sales) { const r = row(s.userId); r.count++; r.totalPiasters += s.totalPiasters; }
    for (const x of returns) { const r = row(x.userId); r.returnsCount++; r.returnsPiasters += x.refundTotalPiasters; }
    return { from: q.from, to: q.to, rows: [...m.values()].sort((a, b) => b.totalPiasters - a.totalPiasters) };
  }

  @Need('reports') @Get('shifts') async shifts(@Query('from') from?: string, @Query('to') to?: string) {
    const q = range(from, to);
    const rows = await this.db.shift.findMany({ where: { openedAt: { gte: q.start, lt: q.end } }, orderBy: { id: 'desc' }, include: { user: { select: { fullName: true } }, sales: { select: { totalPiasters: true } } } });
    return { from: q.from, to: q.to, rows: rows.map(s => ({ id: s.id, cashier: s.user.fullName, openedAt: s.openedAt, closedAt: s.closedAt, floatPiasters: s.floatPiasters,
      salesPiasters: s.sales.reduce((a, x) => a + x.totalPiasters, 0), expectedPiasters: s.expectedPiasters, countedPiasters: s.countedPiasters,
      differencePiasters: s.countedPiasters === null || s.expectedPiasters === null ? null : s.countedPiasters - s.expectedPiasters })) };
  }

  /**
   * إقفال الكاشير اليومي: يوم واحد، ولكل كاشير مبيعاته ونقديته وآجله ومرتجعه،
   * والدرج: المتوقع والمعدود والفرق (بالموجب زيادة، بالسالب عجز).
   */
  @Need('reports') @Get('cashier-day') async cashierDay(@Query('date') date?: string) {
    const q = range(date, date);
    const { sales, returns } = await this.load(q);
    const users = await this.db.user.findMany({ select: { id: true, fullName: true } });
    const name = new Map(users.map(u => [u.id, u.fullName]));
    const shifts = await this.db.shift.findMany({ where: { openedAt: { gte: q.start, lt: q.end } }, orderBy: { id: 'asc' } });
    const m = new Map<number, any>();
    const row = (id: number) => { if (!m.has(id)) m.set(id, { userId: id, name: name.get(id) ?? '-', shifts: 0, openShifts: 0, count: 0,
      salesPiasters: 0, cashPiasters: 0, cardPiasters: 0, walletPiasters: 0, instapayPiasters: 0, creditPiasters: 0, returnsPiasters: 0, expectedPiasters: 0, countedPiasters: 0, differencePiasters: 0 }); return m.get(id); };
    for (const s of shifts) {
      const r = row(s.userId); r.shifts++;
      if (s.closedAt == null) r.openShifts++;
      if (s.expectedPiasters != null) r.expectedPiasters += s.expectedPiasters;
      if (s.countedPiasters != null) { r.countedPiasters += s.countedPiasters; r.differencePiasters += s.countedPiasters - (s.expectedPiasters ?? 0); }
    }
    for (const s of sales) {
      const r = row(s.userId); r.count++; r.salesPiasters += s.totalPiasters;
      const cash = s.cashPiasters - s.changePiasters;
      r.cashPiasters += cash; r.cardPiasters += s.cardPiasters;
      // المحفظة والإنستاباي مابيدخلوش الدرج: بيتفرزوا لوحدهم والآجل بيتحسب بعدهم
      r.walletPiasters += s.walletPiasters; r.instapayPiasters += s.instapayPiasters;
      r.creditPiasters += s.totalPiasters - cash - s.cardPiasters - s.walletPiasters - s.instapayPiasters;
    }
    for (const x of returns) row(x.userId).returnsPiasters += x.refundTotalPiasters;
    const rows = [...m.values()].sort((a, b) => b.salesPiasters - a.salesPiasters);
    const sum = (k: string) => rows.reduce((a, r) => a + r[k], 0);
    return { date: q.from, openShifts: sum('openShifts'), rows,
      totals: { shifts: sum('shifts'), count: sum('count'), salesPiasters: sum('salesPiasters'), cashPiasters: sum('cashPiasters'), cardPiasters: sum('cardPiasters'),
        creditPiasters: sum('creditPiasters'), returnsPiasters: sum('returnsPiasters'), expectedPiasters: sum('expectedPiasters'), countedPiasters: sum('countedPiasters'), differencePiasters: sum('differencePiasters') } };
  }

  @Need('reports') @Get('returns') async returnsReport(@Query('from') from?: string, @Query('to') to?: string) {
    const q = range(from, to), { returns } = await this.load(q);
    const users = await this.db.user.findMany({ select: { id: true, fullName: true } });
    const name = new Map(users.map(u => [u.id, u.fullName]));
    const byReason: Record<string, { count: number; totalPiasters: number }> = {};
    for (const r of returns) { const b = (byReason[r.reason] ??= { count: 0, totalPiasters: 0 }); b.count++; b.totalPiasters += r.refundTotalPiasters; }
    return { from: q.from, to: q.to, byReason, totalPiasters: returns.reduce((a, r) => a + r.refundTotalPiasters, 0),
      rows: returns.map(r => ({ returnNumber: r.number, saleNumber: r.sale.number, at: r.at, cashier: name.get(r.userId) ?? '-', approvedBy: r.approvedById ? name.get(r.approvedById) ?? null : null,
        reason: r.reason, damaged: r.damaged, totalPiasters: r.refundTotalPiasters, cashPiasters: r.refundCashPiasters, cardPiasters: r.refundCardPiasters })) };
  }

  @Need('reports') @Get('stock') async stock() {
    const v = await this.stockValue();
    const low = await this.db.$queryRaw`SELECT id, name, stock, "minStock", "unitType" FROM "Item" WHERE "activityId" = ${act()} AND active AND stock <= "minStock" ORDER BY name`;
    const n = await this.db.item.count({ where: { active: true } });
    return { ...v, itemCount: n, low };
  }

  @Need('reports') @Get('daily') async daily(@Query('date') date?: string) {
    const d = date ?? new Date().toISOString().slice(0, 10);
    const from = new Date(`${d}T00:00:00.000Z`), to = new Date(from.getTime() + 86400000);
    const s = await this.db.sale.aggregate({ where: { at: { gte: from, lt: to }, status: 'POSTED' },
      _sum: { totalPiasters: true, cashPiasters: true, cardPiasters: true }, _count: true });
    // ids picked with the same Prisma filter as the totals above: a raw date compare shifts with the PC's time zone
    const ids = (await this.db.sale.findMany({ where: { at: { gte: from, lt: to }, status: 'POSTED' }, select: { id: true } })).map(x => x.id);
    const p = await this.db.$queryRaw<{ profit: bigint | null }[]>`
      SELECT SUM(CASE WHEN i."unitType" = 'WEIGHT' THEN ROUND((l."unitPricePiasters" - l."unitCostPiasters")::numeric * l.qty / 1000) ELSE (l."unitPricePiasters" - l."unitCostPiasters") * l.qty END - l."lineDiscountPiasters") AS profit
      FROM "SaleLine" l JOIN "Sale" s ON s.id = l."saleId" JOIN "Item" i ON i.id = l."itemId" WHERE s.id = ANY(${ids}::int[])`;
    return { date: d, count: s._count, totalPiasters: s._sum.totalPiasters ?? 0, cashPiasters: s._sum.cashPiasters ?? 0,
      cardPiasters: s._sum.cardPiasters ?? 0, profitEstimatePiasters: Number(p[0]?.profit ?? 0) };
  }
  /**
   * مكان الفلوس دلوقتي: الدرج (المفروض في ورديات مفتوحة) + كل خزنة وكل حساب بنكي، والإجمالي.
   * ومعاهم حركة الفترة (إيداع/سحب لكل حساب) والمصروفات مقسومة على مصدرها.
   * التحويلات بين الحسابات بتتعرض لوحدها ومابتتحسبش لا إيداع ولا مصروف — الفلوس بتتنقل بين مكانين.
   */
  @Need('reports') @Get('money') async money(@Query('from') from?: string, @Query('to') to?: string) {
    const q = range(from, to);
    const accounts = await this.db.moneyAccount.findMany({ where: { active: true }, orderBy: [{ type: 'asc' }, { id: 'asc' }] });
    const openShifts = await this.db.shift.findMany({ where: { closedAt: null } });
    let drawer = 0;
    for (const sh of openShifts) drawer += (await this.shiftsService.summary(sh.id)).expectedPiasters;
    const moves = await this.db.accountMove.findMany({ where: { at: { gte: q.start, lt: q.end } } });
    const perAccount = accounts.map(a => {
      const mine = moves.filter(m => m.accountId === a.id);
      const real = mine.filter(m => m.refType !== 'TRANSFER');
      return { id: a.id, name: a.name, type: a.type, typeName: a.type === 'BANK' ? 'حساب بنكي' : 'خزنة', balancePiasters: a.balancePiasters,
        inPiasters: real.filter(m => m.kind === 'IN').reduce((x, m) => x + m.amountPiasters, 0),
        outPiasters: real.filter(m => m.kind === 'OUT').reduce((x, m) => x + m.amountPiasters, 0),
        transferInPiasters: mine.filter(m => m.refType === 'TRANSFER' && m.kind === 'IN').reduce((x, m) => x + m.amountPiasters, 0),
        transferOutPiasters: mine.filter(m => m.refType === 'TRANSFER' && m.kind === 'OUT').reduce((x, m) => x + m.amountPiasters, 0) };
    });
    const safePiasters = accounts.filter(a => a.type === 'SAFE').reduce((x, a) => x + a.balancePiasters, 0);
    const bankPiasters = accounts.filter(a => a.type === 'BANK').reduce((x, a) => x + a.balancePiasters, 0);
    // المصروفات: كل مصروف بيتحسب مرة واحدة، على المصدر اللي اتدفع منه فعلاً
    const expenses = await this.db.expense.findMany({ where: { at: { gte: q.start, lt: q.end } }, include: { category: { select: { name: true } } } });
    const nameOf = new Map(accounts.map(a => [a.id, a.name]));
    const bySourceMap = new Map<string, { source: string; label: string; piasters: number }>();
    const addSrc = (key: string, label: string, piasters: number) => {
      const row = bySourceMap.get(key) ?? { source: key, label, piasters: 0 };
      row.piasters += piasters; bySourceMap.set(key, row);
    };
    for (const e of expenses) {
      if (e.paidFromAccountId != null) addSrc(`account:${e.paidFromAccountId}`, nameOf.get(e.paidFromAccountId) ?? 'حساب', e.amountPiasters);
      else if (e.fromDrawer) addSrc('drawer', 'من الدرج', e.amountPiasters);
      else addSrc('outside', 'من برّه (مش من الدرج ولا حساب)', e.amountPiasters);
    }
    const bySource = [...bySourceMap.values()];
    const transfers = await this.db.accountTransfer.findMany({ where: { at: { gte: q.start, lt: q.end } } });
    return {
      from: q.from, to: q.to,
      cash: { drawerPiasters: drawer, safePiasters, bankPiasters, totalPiasters: drawer + safePiasters + bankPiasters, openShifts: openShifts.length },
      accounts: perAccount,
      period: {
        inPiasters: perAccount.reduce((x, a) => x + a.inPiasters, 0),
        outPiasters: perAccount.reduce((x, a) => x + a.outPiasters, 0),
        transferPiasters: transfers.reduce((x, t) => x + t.amountPiasters, 0),
        transferCount: transfers.length,
      },
      expenses: { totalPiasters: expenses.reduce((x, e) => x + e.amountPiasters, 0), bySource },
    };
  }

  @Need('reports') @Get('stock-value') async stockValue() {
    const r = await this.db.$queryRaw<{ v: bigint | null }[]>`SELECT SUM(CASE WHEN "unitType" = 'WEIGHT' THEN ROUND(stock::numeric * "costPiasters" / 1000) ELSE stock::numeric * "costPiasters" END) AS v FROM "Item" WHERE "activityId" = ${act()} AND active`;
    return { stockValueAtCostPiasters: Number(r[0]?.v ?? 0) };
  }
}
