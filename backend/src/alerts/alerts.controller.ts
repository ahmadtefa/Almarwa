import { Body, Controller, Get, Param, ParseIntPipe, Post, Req } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { Need } from '../auth/guard';
import { fail } from '../common/errors';

/** Reorder alerts: what reached its minimum and still needs ordering. An alert closes only by a purchase or a reasoned dismissal. */
@Need('purchase')
@Controller('alerts')
export class AlertsController {
  constructor(private db: PrismaService) {}

  private async withDetails(rows: any[]) {
    const out = [];
    const sup = new Map((await this.db.party.findMany({ where: { id: { in: [...new Set(rows.map(a => a.item.supplierId).filter((x: any) => x != null))] as number[] } }, select: { id: true, name: true } })).map(p => [p.id, p.name]));
    for (const a of rows) {
      const last = await this.db.purchaseLine.findFirst({ where: { itemId: a.itemId, purchase: { supplierId: { not: null } } }, orderBy: { id: 'desc' }, select: { purchase: { select: { supplier: { select: { name: true } } } } } });
      const target = a.item.minStock * 2; // suggested: refill up to twice the reorder point
      out.push({ id: a.id, createdAt: a.createdAt, item: { id: a.item.id, name: a.item.name, unitType: a.item.unitType, barcode: a.item.barcode, shelf: a.item.shelf },
        stock: a.item.stock, minStock: a.item.minStock, suggestedQty: Math.max(target - a.item.stock, 1), supplierId: a.item.supplierId ?? null, supplierName: (a.item.supplierId != null ? sup.get(a.item.supplierId) : null) ?? last?.purchase.supplier?.name ?? null });
    }
    return out;
  }

  @Get() async open() {
    const rows = await this.db.stockAlert.findMany({ where: { resolvedAt: null }, orderBy: { createdAt: 'asc' }, include: { item: true } });
    return { count: rows.length, rows: await this.withDetails(rows) };
  }

  /** Closed alerts: ordered (with the purchase number) or dismissed (with who, when and why). */
  @Get('history') async history() {
    const rows = await this.db.stockAlert.findMany({ where: { resolvedAt: { not: null } }, orderBy: { resolvedAt: 'desc' }, take: 50,
      include: { item: { select: { id: true, name: true, unitType: true } }, dismissedBy: { select: { fullName: true } } } });
    const purchases = await this.db.purchase.findMany({ where: { id: { in: rows.map(r => r.purchaseId).filter((x): x is number => x != null) } }, select: { id: true, number: true } });
    const num = new Map(purchases.map(p => [p.id, p.number]));
    return rows.map(a => ({ id: a.id, item: a.item.name, createdAt: a.createdAt, resolvedAt: a.resolvedAt, how: a.how,
      purchaseNumber: a.purchaseId != null ? num.get(a.purchaseId) ?? null : null, dismissedBy: a.dismissedBy?.fullName ?? null, dismissReason: a.dismissReason }));
  }

  @Post(':id/dismiss') async dismiss(@Param('id', ParseIntPipe) id: number, @Body() b: { reason?: string }, @Req() r: any) {
    const reason = (b.reason ?? '').trim().slice(0, 200);
    if (!reason) fail('سبب الإخفاء إجباري.', 'اكتب ليه التنبيه ده مش محتاج طلب (مثال: الصنف اتوقف).');
    const a = await this.db.stockAlert.findUnique({ where: { id } });
    if (!a) fail('التنبيه ده مش موجود.', 'حدّث القايمة.', 404);
    if (a!.resolvedAt) fail('التنبيه ده اتقفل قبل كده.', 'حدّث القايمة.', 409);
    return this.db.stockAlert.update({ where: { id }, data: { resolvedAt: new Date(), how: 'DISMISSED', dismissedById: r.user.sub, dismissReason: reason } });
  }
}
