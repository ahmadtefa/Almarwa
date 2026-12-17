import { Injectable } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { PrismaService } from '../prisma.service';
import { activityId as act } from '../common/activity-context';
import { fail } from '../common/errors';
import { isPaired } from '../kayan/paired';
import { audit } from '../common/audit';
import { marginSettings, repriceAfterCost } from '../common/reprice';

@Injectable()
export class StockService {
  constructor(private db: PrismaService) {}

  /** Single place that changes stock. Never lets stock go below zero. */
  async move(tx: Prisma.TransactionClient, itemId: number, type: 'RECEIVE'|'SALE'|'RETURN'|'ADJUST'|'WRITE_OFF'|'PURCHASE'|'PURCHASE_RETURN',
             qty: number, userId: number, note?: string, refSaleId?: number) {
    if (!Number.isInteger(qty) || qty === 0) fail('الكمية غير صحيحة.', 'اكتب عدد صحيح غير صفر.');
    if (qty < 0) {
      const r = await tx.item.updateMany({ where: { id: itemId, stock: { gte: -qty } }, data: { stock: { increment: qty } } });
      if (r.count === 0) {
        const it = await tx.item.findUnique({ where: { id: itemId } });
        // Paired, the balance is the office's balance, and the refusal is the
        // office's own sentence (409 row 42).
        if (await isPaired(tx)) {
          fail(`الكمية المطلوبة أكبر من الرصيد المتاح من ${it?.name ?? itemId}، والبيع بالسالب مش ممكن.`, 'تقليل الكمية، أو مراجعة رصيد الصنف، أو استلام بضاعة الأول.');
        }
        fail(`الكمية المطلوبة من «${it?.name ?? itemId}» أكبر من الرصيد (${it?.stock ?? 0}).`, 'قلّل الكمية أو سجّل استلام بضاعة الأول.');
      }
    } else {
      await tx.item.update({ where: { id: itemId }, data: { stock: { increment: qty } } });
    }
    await tx.stockMove.create({ data: { activityId: act(),  itemId, type, qty, note, refSaleId, userId } });
    if (qty < 0 && (type === 'SALE' || type === 'WRITE_OFF')) await this.consumeBatches(tx, itemId, -qty);
    if (qty < 0) {
      // reorder alert: opens once when the item reaches its minimum and stays until a purchase covers it or someone dismisses it
      const it = await tx.item.findUnique({ where: { id: itemId }, select: { stock: true, minStock: true, active: true } });
      if (it && it.active && it.minStock > 0 && it.stock <= it.minStock) {
        const open = await tx.stockAlert.findFirst({ where: { itemId, resolvedAt: null }, select: { id: true } });
        if (!open) await tx.stockAlert.create({ data: { activityId: act(),  itemId } });
      }
    }
  }

  /**
   * Goods coming back from a customer re-enter at the cost they LEFT with (the sale line's snapshot), not at today's average,
   * and the item's average is recalculated with them. [unitCostBase] is per base unit (per kg for weighed items).
   */
  async returnFromSale(tx: Prisma.TransactionClient, itemId: number, qty: number, unitCostBase: number, userId: number, note: string, refSaleId: number) {
    const rows = await tx.$queryRaw<{ stock: number; costPiasters: number }[]>`SELECT stock, "costPiasters" FROM "Item" WHERE id = ${itemId} AND "activityId" = ${act()} FOR UPDATE`;
    const cur = rows[0];
    await this.move(tx, itemId, 'RETURN', qty, userId, note, refSaleId);
    if (!cur) return;
    const newCost = cur.stock + qty > 0 ? Math.round((cur.stock * cur.costPiasters + qty * unitCostBase) / (cur.stock + qty)) : Math.round(unitCostBase);
    if (newCost !== cur.costPiasters) await tx.item.update({ where: { id: itemId }, data: { costPiasters: newCost } });
  }

  /** FEFO: the batch expiring first is sold first. Stock older than batch tracking has no batch and is skipped. */
  private async consumeBatches(tx: Prisma.TransactionClient, itemId: number, qty: number) {
    let left = qty;
    const batches = await tx.stockBatch.findMany({ where: { activityId: act(), itemId, qty: { gt: 0 } }, orderBy: { expiry: 'asc' } });
    for (const b of batches) {
      if (left <= 0) break;
      const take = Math.min(b.qty, left);
      await tx.stockBatch.update({ where: { id: b.id }, data: { qty: b.qty - take } });
      left -= take;
    }
  }

  /** Batches of expiry-tracked items expiring within [days] (plus any already expired). The «قربت تنتهي» report. */
  async expiring(days: number) {
    if (!Number.isInteger(days) || days < 1 || days > 365) fail('عدد الأيام غير صحيح.', 'اكتب رقم صحيح من 1 إلى 365.');
    const now = new Date();
    const todayUtc = Date.UTC(now.getFullYear(), now.getMonth(), now.getDate());
    const until = new Date(todayUtc + days * 86_400_000);
    const rows = await this.db.stockBatch.findMany({ where: { qty: { gt: 0 }, expiry: { lte: until } }, include: { item: { select: { id: true, name: true, unitType: true } } }, orderBy: { expiry: 'asc' }, take: 500 });
    return rows.map(b => ({ itemId: b.item.id, name: b.item.name, unitType: b.item.unitType, expiry: b.expiry, qty: b.qty,
      daysLeft: Math.round((new Date(b.expiry).getTime() - todayUtc) / 86_400_000) }));
  }

  /** Manual receive of one item. A given cost mixes with the shelf as a weighted average, never an overwrite. */
  receive(itemId: number, qty: number, userId: number, costPiasters?: number, expiry?: string) {
    if (qty <= 0) fail('كمية الاستلام لازم تكون أكبر من صفر.', 'اكتب عدد صحيح موجب.');
    return this.db.$transaction(async tx => {
      const it0 = await tx.item.findUnique({ where: { id: itemId }, select: { hasExpiry: true, name: true } });
      if (!it0) fail('الصنف مش موجود.', 'اختار صنف من القائمة.', 404);
      let expiryDate: Date | null = null;
      if (it0.hasExpiry) {
        // a calendar day, stored as its UTC midnight: a local-midnight Date lands on the day before in the date column
        const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec((expiry ?? '').trim());
        if (!m) fail(`«${it0.name}» له تاريخ صلاحية.`, 'اكتب تاريخ صلاحية التشغيلة المستلمة (سنة-شهر-يوم، مثل 2027-01-15).');
        const d = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
        const now = new Date();
        if (d.getTime() < Date.UTC(now.getFullYear(), now.getMonth(), now.getDate())) fail('تاريخ الصلاحية عدّى.', 'راجع التاريخ المكتوب على العبوة، ومتستلمش بضاعة منتهية.');
        expiryDate = d;
      }
      if (costPiasters !== undefined) {
        if (!Number.isInteger(costPiasters) || costPiasters < 0) fail('التكلفة غير صحيحة.', 'اكتب التكلفة بالأرقام (صفر أو أكبر).');
        const rows = await tx.$queryRaw<{ stock: number; costPiasters: number }[]>`SELECT stock, "costPiasters" FROM "Item" WHERE id = ${itemId} AND "activityId" = ${act()} FOR UPDATE`;
        if (!rows.length) fail('الصنف مش موجود.', 'اختار صنف من القائمة.', 404);
        const cur = rows[0];
        const newCost = cur.stock + qty > 0 ? Math.round((cur.stock * cur.costPiasters + qty * costPiasters) / (cur.stock + qty)) : costPiasters;
        await this.move(tx, itemId, 'RECEIVE', qty, userId);
        await tx.item.update({ where: { id: itemId }, data: { costPiasters: newCost } });
        // الاستلام المباشر بيعيد تسعير البيع زي فاتورة الشراء بالظبط
        await repriceAfterCost(tx, itemId, userId, 'استلام مباشر', await marginSettings(tx));
      } else {
        await this.move(tx, itemId, 'RECEIVE', qty, userId);
      }
      if (expiryDate) await tx.stockBatch.create({ data: { activityId: act(), itemId, expiry: expiryDate, qty } });
    });
  }

  /** Finish a stocktake in one go: every counted item is set, the answer is the per-item differences and their totals. */
  async countMany(userId: number, counts: { itemId: number; counted: number }[], note?: string, withValue = false) {
    if (!Array.isArray(counts) || !counts.length) fail('قائمة الجرد فاضية.', 'عدّ صنف واحد على الأقل.');
    if (counts.length > 2000) fail('عدد الأصناف كبير.', 'اقسم الجرد على مرتين.');
    const seen = new Set<number>();
    return this.db.$transaction(async tx => {
      const rows = [];
      for (const c of [...counts].sort((a, b) => a.itemId - b.itemId)) {
        if (seen.has(c.itemId)) fail('صنف مكرر في الجرد.', 'كل صنف يتعد مرة واحدة.');
        seen.add(c.itemId);
        if (!Number.isInteger(c.counted) || c.counted < 0) fail('الكمية المعدودة غير صحيحة.', 'اكتب عدد صفر أو أكبر.');
        const found = await tx.$queryRaw<{ stock: number; name: string; costPiasters: number; unitType: string }[]>`SELECT stock, name, "costPiasters", "unitType" FROM "Item" WHERE id = ${c.itemId} AND "activityId" = ${act()} FOR UPDATE`;
        if (!found.length) fail('صنف في الجرد مش موجود.', 'حدّث القايمة وجرّب تاني.', 404);
        const before = found[0].stock, diff = c.counted - before;
        if (diff !== 0) await this.move(tx, c.itemId, 'ADJUST', diff, userId, note ?? 'جرد');
        // the value of the difference at the shelf's average cost; only for someone who may see cost
        const valuePiasters = withValue ? Math.round((diff * found[0].costPiasters) / (found[0].unitType === 'WEIGHT' ? 1000 : 1)) : undefined;
        rows.push({ itemId: c.itemId, name: found[0].name, before, after: c.counted, diff, ...(withValue ? { valuePiasters } : {}) });
      }
      const changed = rows.filter(r => r.diff !== 0);
      if (changed.length) {
        const val = withValue ? rows.reduce((a, r: any) => a + (r.valuePiasters ?? 0), 0) : undefined;
        await audit(tx, { userId, action: 'stocktake_diff', detail: `جرد: ${changed.length} صنف فيهم فرق (زيادة ${changed.filter(r => r.diff > 0).reduce((a, r) => a + r.diff, 0)} / عجز ${changed.filter(r => r.diff < 0).reduce((a, r) => a - r.diff, 0)})`, amountPiasters: val });
      }
      return { rows, summary: { counted: rows.length, changed: changed.length,
        plus: changed.filter(r => r.diff > 0).reduce((a, r) => a + r.diff, 0), minus: changed.filter(r => r.diff < 0).reduce((a, r) => a - r.diff, 0),
        ...(withValue ? { valuePiasters: rows.reduce((a, r: any) => a + (r.valuePiasters ?? 0), 0) } : {}) } };
    });
  }
  /** Stocktake: set counted quantity, records the difference. */
  count(itemId: number, counted: number, userId: number, note?: string) {
    if (!Number.isInteger(counted) || counted < 0) fail('الكمية المعدودة غير صحيحة.', 'اكتب عدد صفر أو أكبر.');
    return this.db.$transaction(async tx => {
      // lock the row first: a sale that commits meanwhile cannot make the difference stale
      const rows = await tx.$queryRaw<{ stock: number }[]>`SELECT stock FROM "Item" WHERE id = ${itemId} AND "activityId" = ${act()} FOR UPDATE`;
      if (!rows.length) fail('الصنف مش موجود.', 'اختار صنف من القائمة.', 404);
      const before = rows[0].stock;
      const diff = counted - before;
      if (diff !== 0) await this.move(tx, itemId, 'ADJUST', diff, userId, note ?? 'جرد');
      if (diff !== 0) await audit(tx, { userId, action: 'stocktake_diff', detail: `جرد: الرصيد اتعدّل من ${before} لـ ${counted}` });
      return { itemId, before, after: counted, diff };
    });
  }
  writeOff(itemId: number, qty: number, reason: string, userId: number) {
    if (!reason?.trim()) fail('سبب الإعدام فاضي.', 'اكتب السبب (تالف، منتهي، ...).');
    if (qty <= 0) fail('كمية الإعدام لازم تكون أكبر من صفر.', 'اكتب عدد صحيح موجب.');
    return this.db.$transaction(async tx => {
      const r = await this.move(tx, itemId, 'WRITE_OFF', -qty, userId, reason);
      const it = await tx.item.findUnique({ where: { id: itemId }, select: { name: true } });
      await audit(tx, { userId, action: 'stock_writeoff', detail: `إعدام ${qty} من «${it?.name ?? itemId}»: ${reason.trim()}` });
      return r;
    });
  }
  lowStock() {
    // alertOpen says whether an open reorder alert exists: a hand receipt does not close one, a purchase invoice does
    return this.db.$queryRaw`SELECT i.id, i.name, i.stock, i."minStock", (a.id IS NOT NULL) AS "alertOpen"
      FROM "Item" i LEFT JOIN "StockAlert" a ON a."itemId" = i.id AND a."activityId" = i."activityId" AND a."resolvedAt" IS NULL
      WHERE i."activityId" = ${act()} AND i.active AND i.stock <= i."minStock" ORDER BY i.name`;
  }
  history(itemId: number) {
    return this.db.stockMove.findMany({ where: { itemId }, orderBy: { at: 'desc' }, take: 100 });
  }
}
