import { activityId as act } from './activity-context';
import { autoPrice } from './pricing';

/** أقل حاجة محتاجينها من قاعدة البيانات: قراءة الإعدادات. */
export interface SettingsReader {
  setting: { findMany(args: { where: { key: { in: string[] } } }): Promise<{ key: string; value: string }[]> };
}

/** المعاملة اللي إعادة التسعير بتشتغل جواها: قفل على صف الصنف، تعديله، وكتابة السجل. */
export interface RepriceTx {
  $queryRaw<T = unknown>(query: TemplateStringsArray, ...values: unknown[]): Promise<T>;
  item: { update(args: { where: { id: number }; data: Record<string, unknown> }): Promise<unknown> };
  itemPriceLog: { create(args: { data: Record<string, unknown> }): Promise<unknown> };
}

/** صف الصنف اللي بنقراه بالقفل: التكلفة والسعر ونسبته المخصصة. */
interface CostRow {
  priceSource: string;
  pricePiasters: number;
  wholesalePricePiasters: number;
  marginSalePct: number | null;
  marginWholesalePct: number | null;
  costPiasters: number;
}

/** نسب الإعدادات اللي بيعتمد عليها حساب السعر التلقائي. */
export async function marginSettings(db: SettingsReader) {
  const rows = await db.setting.findMany({ where: { key: { in: ['marginSalePct', 'marginWholesalePct'] } } });
  const m = new Map(rows.map(r => [r.key, r.value]));
  return { sale: m.get('marginSalePct'), wholesale: m.get('marginWholesalePct') };
}

/**
 * إعادة تسعير البيع بعد تغيّر التكلفة (استلام بضاعة): جوه نفس معاملة الاستلام، وبقفل على صف الصنف.
 * بتشتغل للأصناف اللي سعرها AUTO بس — أي صنف سعره اتحدد بإيد أو نسبة مخصصة له بتتعامل بنسبته هو.
 * كل تغيير بيتسجل في ItemPriceLog بسببه (رقم الفاتورة) عشان يبان في سجل تغييرات الأسعار.
 * بترجّع التغيير اللي حصل، أو null لو مفيش.
 */
export async function repriceAfterCost(tx: RepriceTx, itemId: number, userId: number, reason: string, settings: { sale?: string; wholesale?: string }) {
  const rows = await tx.$queryRaw<CostRow[]>`
    SELECT "priceSource", "pricePiasters", "wholesalePricePiasters", "marginSalePct", "marginWholesalePct", "costPiasters"
    FROM "Item" WHERE id = ${itemId} AND "activityId" = ${act()} FOR UPDATE`;
  const it = rows[0];
  if (!it) return null;
  const next = autoPrice(it, it.costPiasters, settings);
  if (!next) return null;
  const saleMoved = next.salePiasters !== it.pricePiasters;
  const wsMoved = next.wholesalePiasters != null && next.wholesalePiasters !== it.wholesalePricePiasters;
  if (!saleMoved && !wsMoved) return null;
  await tx.item.update({ where: { id: itemId }, data: {
    ...(saleMoved ? { pricePiasters: next.salePiasters, priceChangedAt: new Date() } : {}),
    ...(wsMoved ? { wholesalePricePiasters: next.wholesalePiasters } : {}),
  } });
  if (saleMoved) await tx.itemPriceLog.create({ data: { activityId: act(), itemId, userId,
    oldPiasters: it.pricePiasters, newPiasters: next.salePiasters, source: 'AUTO', note: reason } });
  return { saleOld: it.pricePiasters, saleNew: next.salePiasters, wholesaleOld: it.wholesalePricePiasters, wholesaleNew: next.wholesalePiasters, saleMoved, wsMoved };
}
