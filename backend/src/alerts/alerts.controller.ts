import { Body, Controller, Get, Param, ParseIntPipe, Post, Req } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { Need } from '../auth/guard';
import { fail } from '../common/errors';
import { activityIdOrNull } from '../common/activity-context';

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
      out.push({ id: a.id, createdAt: a.createdAt, kind: a.item.stock <= 0 ? 'OUT' : 'LOW', item: { id: a.item.id, name: a.item.name, unitType: a.item.unitType, barcode: a.item.barcode, shelf: a.item.shelf },
        stock: a.item.stock, minStock: a.item.minStock, suggestedQty: Math.max(target - a.item.stock, 1), supplierId: a.item.supplierId ?? null, supplierName: (a.item.supplierId != null ? sup.get(a.item.supplierId) : null) ?? last?.purchase.supplier?.name ?? null });
    }
    return out;
  }

  /**
   * مفتاح ثابت لكل تنبيه: الصنف أو القسط. «مسح الكل» بيحفظ المفاتيح دي، والتنبيه بيفضل مخفي
   * لحد ما حالته تتغيّر (الصنف يتعمّر ويرجع ينقص تاني) — ساعتها المفتاح يكون اتشال ويرجع يظهر.
   */
  private alertKey(r: any): string {
    if (r.kind === 'INSTALLMENT') return `inst:${r.id}`;
    return `item:${r.item?.id ?? r.id}`;
  }

  private clearedSettingKey(): string { return `alertsCleared:${activityIdOrNull() ?? 1}`; }

  /** المفاتيح اللي اتقفلت بـ«مسح الكل» ولسه حالتها زي ما هي. */
  private async clearedKeys(): Promise<string[]> {
    try {
      const r = await this.db.setting.findUnique({ where: { key: this.clearedSettingKey() } });
      const list = JSON.parse(r?.value ?? '[]');
      return Array.isArray(list) ? list.filter((k: any) => typeof k === 'string') : [];
    } catch { return []; }
  }

  private async putClearedKeys(keys: string[]) {
    const key = this.clearedSettingKey();
    const value = JSON.stringify(keys);
    await this.db.setting.upsert({ where: { key }, create: { key, value }, update: { value } });
  }

  /** التنبيهات المفتوحة كلها قبل أي مسح: النواقص، حد الطلب، والأقساط المتأخرة. */
  private async compose() {
    // تنبيه مفتوح لصنف بقى فوق حد الطلب (اتعمّر) مش تنبيه: بيختفي من الشاشة، ويرجع لو نقص تاني
    const openAlerts = await this.db.stockAlert.findMany({ where: { resolvedAt: null }, orderBy: { createdAt: 'asc' }, include: { item: true } });
    const alerts = openAlerts.filter(a => a.item.active && (a.item.stock <= 0 || a.item.stock <= a.item.minStock));
    const rows = await this.withDetails(alerts);
    // صنف كان في المحل وخلص ومفيش عليه تنبيه مفتوح (مثال: حد الطلب صفر) لسه لازم يظهر في النواقص عشان يتعمّر.
    // الصنف اللي لسه ما دخلش المخزن أصلاً مش «ناقص»: بيتجاهل لحد أول استلام.
    const gone = await this.db.item.findMany({
      where: { active: true, stock: { lte: 0 }, alerts: { none: { resolvedAt: null } } },
      select: { id: true, name: true, unitType: true, barcode: true, shelf: true, stock: true, minStock: true, supplierId: true },
      orderBy: { name: 'asc' }, take: 500,
    });
    const moved = gone.length ? new Set((await this.db.stockMove.findMany({ where: { itemId: { in: gone.map(g => g.id) } }, select: { itemId: true }, distinct: ['itemId'] })).map(m => m.itemId)) : new Set<number>();
    const bare = gone.filter(g => moved.has(g.id));
    const supIds = [...new Set(bare.map(b => b.supplierId).filter((x): x is number => x != null))];
    const sup = new Map((supIds.length ? await this.db.party.findMany({ where: { id: { in: supIds } }, select: { id: true, name: true } }) : []).map(p => [p.id, p.name]));
    const extra = bare.map(it => ({ id: null, createdAt: null, kind: 'OUT',
      item: { id: it.id, name: it.name, unitType: it.unitType, barcode: it.barcode, shelf: it.shelf },
      stock: it.stock, minStock: it.minStock, suggestedQty: Math.max(it.minStock * 2 - it.stock, 1),
      supplierId: it.supplierId ?? null, supplierName: it.supplierId != null ? sup.get(it.supplierId) ?? null : null }));
    // الأقساط المتأخرة: بتنزل في نفس الجرس باسم العميل والمبلغ، وبتقفل لوحدها أول ما القسط يتسدد
    const late = await this.db.installment.findMany({ where: { paidAt: null, dueAt: { lt: new Date() } }, orderBy: { dueAt: 'asc' }, take: 200,
      include: { plan: { include: { party: { select: { id: true, name: true, phone: true } } } } } });
    const inst = late.map(i => ({ id: i.id, createdAt: i.dueAt, kind: 'INSTALLMENT', item: null, stock: 0, minStock: 0, suggestedQty: 0,
      supplierId: null, supplierName: null, partyId: i.plan.partyId, partyName: i.plan.party.name, phone: i.plan.party.phone,
      amountPiasters: i.amountPiasters, dueAt: i.dueAt, seq: i.seq }));
    return [...rows, ...extra, ...inst];
  }

  /**
   * التنبيهات اللي على الشاشة: OUT = صنف خلص من المخزون (نواقص)، LOW = وصل حد الطلب لسه فيه منه.
   * اللي اتقفل بـ«مسح الكل» مش بيرجع مع تحديث ولا إعادة فتح، وبيترجع بس لما حالته تتغيّر.
   */
  @Get() async open() {
    const all = await this.compose();
    const cleared = new Set(await this.clearedKeys());
    const rows = cleared.size ? all.filter(r => !cleared.has(this.alertKey(r))) : all;
    // الأصناف اللي بقت تمام: مفتاحها بيتشال من المسح، فلو نقصت تاني تظهر من جديد
    const live = new Set(all.map(r => this.alertKey(r)));
    const kept = [...cleared].filter(k => live.has(k));
    if (kept.length !== cleared.size) await this.putClearedKeys(kept);
    const out = rows.filter(r => r.kind === 'OUT').length;
    return { count: rows.length, counts: { out, low: rows.filter(r => r.kind === 'LOW').length,
      installment: rows.filter(r => r.kind === 'INSTALLMENT').length }, rows };
  }

  /**
   * «مسح الكل»: التنبيهات المفتوحة كلها تختفي، والجرس يرجع صفر.
   * مابيتمسحش أي بيانات: الصنف رصيده زي ما هو، والقسط لسه على العميل — اللي بيتشال هو التنبيه بس،
   * وبيرجع لو حالته اتغيّرت (اتعمّر ونقص تاني، أو قسط جديد اتأخر).
   */
  @Post('clear') async clear() {
    const all = await this.compose();
    const already = new Set(await this.clearedKeys());
    const visible = all.filter(r => !already.has(this.alertKey(r)));
    if (!visible.length) return { cleared: 0 };
    await this.putClearedKeys([...new Set([...already, ...visible.map(r => this.alertKey(r))])]);
    return { cleared: visible.length };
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
