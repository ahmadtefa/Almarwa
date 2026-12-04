import { Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { activityId as act } from '../common/activity-context';
import { fail } from '../common/errors';
import { normalisePhone } from '../common/phone';

/** Loyalty: a customer number that accumulates the retail value of its posted sales, and tiers set by the owner. */
@Injectable()
export class LoyaltyService {
  constructor(private db: PrismaService) {}

  async tiers() {
    const row = await this.db.setting.findUnique({ where: { key: 'loyaltyTiers' } });
    try {
      const list = JSON.parse(row?.value ?? '[]');
      return Array.isArray(list)
        ? list.filter((t: any) => t && typeof t.name === 'string' && Number.isFinite(t.minPiasters) && t.minPiasters >= 0)
            .map((t: any) => ({ name: String(t.name).slice(0, 30), minPiasters: Math.round(t.minPiasters) }))
            .sort((a: any, b: any) => a.minPiasters - b.minPiasters)
        : [];
    } catch { return []; }
  }

  async saveTiers(list: any) {
    if (!Array.isArray(list)) fail('قائمة الشرائح غير صحيحة.', 'ابعت شرائح فيها اسم ومبلغ.');
    const clean = list.map((t: any) => ({ name: String(t?.name ?? '').trim().slice(0, 30), minPiasters: Math.round(Number(t?.minPiasters ?? 0)) }))
      .filter(t => t.name.length > 0 && Number.isFinite(t.minPiasters) && t.minPiasters >= 0)
      .sort((a, b) => a.minPiasters - b.minPiasters);
    for (let i = 1; i < clean.length; i++) if (clean[i].minPiasters === clean[i - 1].minPiasters)
      fail('شريحتين بنفس المبلغ.', 'خلي كل شريحة بمبلغ مختلف عن اللي قبلها.');
    await this.db.setting.upsert({ where: { key: 'loyaltyTiers' }, create: { key: 'loyaltyTiers', value: JSON.stringify(clean) }, update: { value: JSON.stringify(clean) } });
    return { tiers: clean };
  }

  /** The number as one shape, or a refusal that says what to type. */
  phoneOf(raw?: string | null) {
    const p = normalisePhone(raw);
    if (!p) fail('رقم التليفون غير صحيح.', 'اكتب رقم موبايل مصري 11 رقم يبدأ بـ 01.');
    return p!;
  }

  /** Retail value of the posted sales of this number since its last reset. Wholesale never counts. */
  async totalFor(phone: string) {
    const reset = await this.db.loyaltyReset.findFirst({ where: { phone }, orderBy: { at: 'desc' }, select: { at: true } });
    const from = reset?.at ?? new Date(0);
    // retail value of what he kept: every invoice that is not voided, minus what came back on it. An invoice that
    // came back in part used to leave the count completely, so 1,000 bought and 200 returned showed 0 instead of 800.
    const rows = await this.db.$queryRaw<{ total: bigint | number }[]>`SELECT COALESCE(SUM(
        CASE WHEN l."priceList" = 'RETAIL'
          THEN (CASE WHEN i."unitType" = 'WEIGHT' THEN l."unitPricePiasters" * l.qty / 1000 ELSE l."unitPricePiasters" * l.qty END) - l."lineDiscountPiasters"
          ELSE 0 END), 0) - COALESCE((
        SELECT SUM(rl."amountPiasters")
          FROM "SaleReturnLine" rl
          JOIN "SaleReturn" r ON r.id = rl."returnId" AND r."activityId" = rl."activityId"
          JOIN "SaleLine" sl ON sl.id = rl."saleLineId" AND sl."activityId" = rl."activityId"
          JOIN "Sale" s2 ON s2.id = r."saleId" AND s2."activityId" = r."activityId"
         WHERE s2."activityId" = ${act()} AND s2."loyaltyPhone" = ${phone} AND s2.at > ${from} AND sl."priceList" = 'RETAIL'
           AND s2.status <> 'VOID'), 0) AS total
      FROM "SaleLine" l JOIN "Sale" s ON s.id = l."saleId" JOIN "Item" i ON i.id = l."itemId"
      WHERE s."activityId" = ${act()} AND s."loyaltyPhone" = ${phone} AND s.status <> 'VOID' AND s.at > ${from}`;
    return { totalPiasters: Number(rows[0]?.total ?? 0), sinceAt: from, hasReset: !!reset };
  }

  async summary(rawPhone: string) {
    const phone = this.phoneOf(rawPhone);
    const tiers = await this.tiers();
    const { totalPiasters, sinceAt, hasReset } = await this.totalFor(phone);
    const reached = tiers.filter(t => totalPiasters >= t.minPiasters).sort((a, b) => b.minPiasters - a.minPiasters)[0] ?? null;
    const next = tiers.find(t => t.minPiasters > totalPiasters) ?? null;
    const party = await this.db.party.findFirst({ where: { phone, kind: 'CUSTOMER', active: true }, select: { id: true, name: true, discountPct: true } });
    return { phone, name: party?.name ?? null, partyId: party?.id ?? null, discountPct: party?.discountPct ?? 0, totalPiasters, tier: reached, nextTier: next,
      toNextPiasters: next ? next.minPiasters - totalPiasters : null, sinceAt, hasReset, tiers };
  }

  /** Numbers that accumulate without a customer record: shown on the customers screen next to the real customers. */
  async phones() {
    const rows = await this.db.sale.groupBy({ by: ['loyaltyPhone'], where: { loyaltyPhone: { not: null }, status: 'POSTED' }, _count: { _all: true }, _max: { at: true } });
    const out = [];
    for (const r of rows) {
      const phone = r.loyaltyPhone as string;
      const { totalPiasters, hasReset, sinceAt } = await this.totalFor(phone);
      const party = await this.db.party.findFirst({ where: { phone, kind: 'CUSTOMER', active: true }, select: { id: true, name: true, discountPct: true } });
      out.push({ phone, name: party?.name ?? null, partyId: party?.id ?? null, totalPiasters, salesCount: r._count._all, lastSaleAt: r._max.at, hasReset, sinceAt });
    }
    return out.sort((a, b) => b.totalPiasters - a.totalPiasters);
  }

  /** Zeroing the accumulation only: a dated marker. No sale, invoice or balance is ever touched. */
  async reset(rawPhone: string, userId: number, note?: string) {
    const phone = this.phoneOf(rawPhone);
    const row = await this.db.loyaltyReset.create({ data: { activityId: act(),  phone, userId, note: note?.slice(0, 120) ?? null } });
    const { totalPiasters } = await this.totalFor(phone);
    return { phone, at: row.at, totalPiasters };
  }
}
