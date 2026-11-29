import { Injectable } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { PrismaService } from '../prisma.service';
import { fail } from '../common/errors';

@Injectable()
export class StockService {
  constructor(private db: PrismaService) {}

  /** Single place that changes stock. Never lets stock go below zero. */
  async move(tx: Prisma.TransactionClient, itemId: number, type: 'RECEIVE'|'SALE'|'RETURN'|'ADJUST'|'WRITE_OFF',
             qty: number, userId: number, note?: string, refSaleId?: number) {
    if (!Number.isInteger(qty) || qty === 0) fail('الكمية غير صحيحة.', 'اكتب عدد صحيح غير صفر.');
    if (qty < 0) {
      const r = await tx.item.updateMany({ where: { id: itemId, stock: { gte: -qty } }, data: { stock: { increment: qty } } });
      if (r.count === 0) {
        const it = await tx.item.findUnique({ where: { id: itemId } });
        fail(`الكمية المطلوبة من «${it?.name ?? itemId}» أكبر من الرصيد (${it?.stock ?? 0}).`, 'قلّل الكمية أو سجّل استلام بضاعة الأول.');
      }
    } else {
      await tx.item.update({ where: { id: itemId }, data: { stock: { increment: qty } } });
    }
    await tx.stockMove.create({ data: { itemId, type, qty, note, refSaleId, userId } });
  }

  receive(itemId: number, qty: number, userId: number, costPiasters?: number) {
    if (qty <= 0) fail('كمية الاستلام لازم تكون أكبر من صفر.', 'اكتب عدد صحيح موجب.');
    return this.db.$transaction(async tx => {
      await this.move(tx, itemId, 'RECEIVE', qty, userId);
      if (costPiasters !== undefined) await tx.item.update({ where: { id: itemId }, data: { costPiasters } });
    });
  }
  /** Stocktake: set counted quantity, records the difference. */
  count(itemId: number, counted: number, userId: number, note?: string) {
    if (!Number.isInteger(counted) || counted < 0) fail('الكمية المعدودة غير صحيحة.', 'اكتب عدد صفر أو أكبر.');
    return this.db.$transaction(async tx => {
      // lock the row first: a sale that commits meanwhile cannot make the difference stale
      const rows = await tx.$queryRaw<{ stock: number }[]>`SELECT stock FROM "Item" WHERE id = ${itemId} FOR UPDATE`;
      if (!rows.length) fail('الصنف مش موجود.', 'اختار صنف من القائمة.', 404);
      const before = rows[0].stock;
      const diff = counted - before;
      if (diff !== 0) await this.move(tx, itemId, 'ADJUST', diff, userId, note ?? 'جرد');
      return { itemId, before, after: counted, diff };
    });
  }
  writeOff(itemId: number, qty: number, reason: string, userId: number) {
    if (!reason?.trim()) fail('سبب الإعدام فاضي.', 'اكتب السبب (تالف، منتهي، ...).');
    if (qty <= 0) fail('كمية الإعدام لازم تكون أكبر من صفر.', 'اكتب عدد صحيح موجب.');
    return this.db.$transaction(tx => this.move(tx, itemId, 'WRITE_OFF', -qty, userId, reason));
  }
  lowStock() {
    return this.db.$queryRaw`SELECT id, name, stock, "minStock" FROM "Item" WHERE active AND stock <= "minStock" ORDER BY name`;
  }
  history(itemId: number) {
    return this.db.stockMove.findMany({ where: { itemId }, orderBy: { at: 'desc' }, take: 100 });
  }
}
