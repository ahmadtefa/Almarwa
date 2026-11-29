import { HttpException, Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { StockService } from '../stock/stock.service';
import { fail } from '../common/errors';
import { lineAmount } from '../common/money';

export interface SaleInput {
  lines: { itemId: number; qty: number; lineDiscountPiasters?: number; unitPricePiasters?: number }[];
  clientKey?: string;
  discountPiasters?: number;
  cashPiasters?: number;
  cardPiasters?: number;
}

@Injectable()
export class SalesService {
  constructor(private db: PrismaService, private stock: StockService) {}

  async create(userId: number, input: SaleInput) {
    const key = typeof input.clientKey === 'string' && input.clientKey.length > 0 && input.clientKey.length <= 100 ? input.clientKey : undefined;
    // Retry after a dropped connection: the same key returns the sale that was already saved (never a second one).
    if (key) {
      const prev = await this.db.sale.findUnique({ where: { clientKey: key }, include: { lines: true } });
      if (prev && prev.userId === userId) return prev;
    }
    try {
      return await this.createNew(userId, input, key);
    } catch (e: any) {
      if (key && e?.code === 'P2002') { // two identical requests at once: the loser returns the winner's sale
        const prev = await this.db.sale.findUnique({ where: { clientKey: key }, include: { lines: true } });
        if (prev && prev.userId === userId) return prev;
      }
      throw e;
    }
  }

  private async createNew(userId: number, input: SaleInput, clientKey?: string) {
    if (!input.lines?.length) fail('الفاتورة فاضية.', 'أضف صنف واحد على الأقل.');
    const shift = await this.db.shift.findFirst({ where: { userId, closedAt: null } });
    if (!shift) fail('مفيش وردية مفتوحة.', 'افتح وردية بالضغط على «فتح وردية» وبعدين ابدأ البيع.');

    return this.db.$transaction(async tx => {
      const ids = [...new Set(input.lines.map(l => l.itemId))].sort((a, b) => a - b); // fixed order: no deadlocks
      const items = await tx.item.findMany({ where: { id: { in: ids }, active: true } });
      const byId = new Map(items.map(i => [i.id, i]));
      // The cashier screen sends the price it showed. If it changed since the scan, stop and tell the screen the new prices.
      const changed = input.lines.flatMap(l => {
        const it = byId.get(l.itemId);
        return it && l.unitPricePiasters !== undefined && l.unitPricePiasters !== it.pricePiasters
          ? [{ itemId: it.id, name: it.name, oldPrice: l.unitPricePiasters, newPrice: it.pricePiasters }] : [];
      });
      if (changed.length) {
        const what = `سعر «${changed[0].name}» اتغير من ${changed[0].oldPrice / 100} لـ ${changed[0].newPrice / 100}${changed.length > 1 ? ` (و${changed.length - 1} أصناف تانية)` : ''}.`;
        const fix = 'الأسعار اتحدّثت في الفاتورة. راجع الإجمالي واضغط دفع تاني.';
        throw new HttpException({ message: `${what} ${fix}`, what, fix, code: 'PRICE_CHANGED', changes: changed }, 409);
      }
      let subtotal = 0;
      const lines = input.lines.map(l => {
        const it = byId.get(l.itemId);
        if (!it) fail('صنف في الفاتورة مش موجود أو متوقف.', 'احذفه من الفاتورة وجرّب تاني.');
        if (!Number.isInteger(l.qty) || l.qty <= 0) fail(`كمية «${it!.name}» غير صحيحة.`, it!.unitType === 'WEIGHT' ? 'اكتب الوزن بالجرام (رقم صحيح أكبر من صفر).' : 'اكتب عدد صحيح أكبر من صفر.');
        const ld = l.lineDiscountPiasters ?? 0;
        const gross = lineAmount(it!.unitType, it!.pricePiasters, l.qty);
        if (ld < 0 || ld > gross) fail(`خصم «${it!.name}» غير صحيح.`, 'الخصم لازم يكون من صفر لحد سعر السطر.');
        subtotal += gross - ld;
        return { itemId: it!.id, qty: l.qty, unitPricePiasters: it!.pricePiasters, unitCostPiasters: it!.costPiasters, lineDiscountPiasters: ld, unitType: it!.unitType };
      });
      const discount = input.discountPiasters ?? 0;
      if (discount < 0 || discount > subtotal) fail('خصم الفاتورة غير صحيح.', 'الخصم لازم يكون من صفر لحد إجمالي الفاتورة.');
      const maxPct = Number((await tx.setting.findUnique({ where: { key: 'maxDiscountPct' } }))?.value ?? 100);
      const user = await tx.user.findUnique({ where: { id: userId } });
      if (user!.role === 'CASHIER' && discount * 100 > subtotal * maxPct)
        fail(`الخصم أكبر من المسموح (${maxPct}%).`, 'قلّل الخصم أو اطلب صاحب المحل.', 403);
      const total = subtotal - discount;
      const cash = input.cashPiasters ?? total, card = input.cardPiasters ?? 0;
      if (cash < 0 || card < 0 || card > total) fail('مبلغ الدفع غير صحيح.', 'مبلغ الكارت لا يزيد عن الإجمالي والنقدي صفر أو أكبر.');
      if (cash + card < total) fail(`المدفوع أقل من الإجمالي بمقدار ${(total - cash - card) / 100}.`, 'زوّد المبلغ المدفوع.');
      const change = cash + card - total;
      if (change > cash) fail('الباقي أكبر من النقدي.', 'قلّل مبلغ الكارت.');

      // gapless receipt number (row lock serialises concurrent sales; short transaction)
      await tx.counter.upsert({ where: { name: 'sale' }, create: { name: 'sale', value: 0 }, update: {} });
      const c = await tx.$queryRaw<{ value: number }[]>`UPDATE "Counter" SET value = value + 1 WHERE name = 'sale' RETURNING value`;
      const sale = await tx.sale.create({ data: {
        number: c[0].value, clientKey, shiftId: shift!.id, userId, subtotalPiasters: subtotal, discountPiasters: discount,
        totalPiasters: total, cashPiasters: cash, cardPiasters: card, changePiasters: change,
        lines: { create: lines.map(({ unitType, ...rest }) => rest) } }, include: { lines: true } });
      for (const l of [...lines].sort((a, b) => a.itemId - b.itemId))
        await this.stock.move(tx, l.itemId, 'SALE', -l.qty, userId, undefined, sale.id);
      return sale;
    });
  }

  /** Return the whole receipt: stock back, receipt marked, a negative return record is linked. */
  async returnSale(userId: number, number: number) {
    // the refund leaves the drawer of the shift that is open now, so it must be counted on that shift
    const shift = await this.db.shift.findFirst({ where: { userId, closedAt: null } });
    if (!shift) fail('مفيش وردية مفتوحة.', 'افتح وردية الأول علشان المرتجع يتسجل على الدرج.');
    return this.db.$transaction(async tx => {
      const s = await tx.sale.findUnique({ where: { number }, include: { lines: true } });
      if (!s) fail('رقم الفاتورة مش موجود.', 'راجع الرقم المكتوب على الإيصال.', 404);
      if (s!.status === 'RETURNED') fail('الفاتورة دي اترجعت قبل كده.', 'مفيش حاجة تانية تتعمل.');
      // refund the way it was paid: cash that stayed in the drawer (cash - change), and the card part
      const refundCash = s!.cashPiasters - s!.changePiasters, refundCard = s!.cardPiasters;
      const flag = await tx.sale.updateMany({ where: { id: s!.id, status: 'POSTED' },
        data: { status: 'RETURNED', returnedAt: new Date(), returnShiftId: shift!.id, refundCashPiasters: refundCash, refundCardPiasters: refundCard } });
      if (flag.count === 0) fail('الفاتورة دي اترجعت قبل كده.', 'مفيش حاجة تانية تتعمل.');
      for (const l of [...s!.lines].sort((a, b) => a.itemId - b.itemId))
        await this.stock.move(tx, l.itemId, 'RETURN', l.qty, userId, `مرتجع فاتورة ${number}`, s!.id);
      return { number, refundPiasters: s!.totalPiasters, refundCashPiasters: refundCash, refundCardPiasters: refundCard };
    });
  }

  byNumber(number: number) { return this.db.sale.findUnique({ where: { number }, include: { lines: { include: { item: true } } } }); }
}
