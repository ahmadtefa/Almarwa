/** حسابات النسب: سعر البيع والجملة والتقسيط كلها من سعر الشراء.
 *  النسب بتتحدد في الإعدادات كافتراضي، وللصنف لوحده لو صاحب المحل عدّلها.
 *  القاعدة اللي اتفقنا عليها: التقسيط نسبة لكل شهر، فإجمالي التقسيط بيكبر مع عدد الشهور. */

/** قيم البداية في الإعدادات: نسبة ربح البيع، الجملة، نسبة الشهر في التقسيط، والشهور الافتراضية للعرض. */
export const PRICE_DEFAULTS: Record<string, string> = {
  marginSalePct: '25',
  marginWholesalePct: '15',
  marginInstMonthlyPct: '5',
  instDefaultMonths: '6',
};

/** سعر من التكلفة بنسبة ربح: التكلفة × (1 + النسبة/100)، لأقرب قرش. */
export function priceFromCost(costPiasters: number, pct: number): number {
  if (!Number.isFinite(costPiasters) || costPiasters <= 0) return 0;
  if (!Number.isFinite(pct) || pct < 0) return 0;
  return Math.round(costPiasters * (1 + pct / 100));
}

/** سعر التقسيط لعدد شهور: سعر البيع (الكاش) × (1 + نسبة الشهر × الشهور / 100)، لأقرب قرش.
 *  الأساس هو سعر البيع المحفوظ على الصنف بعد أي تعديل يدوي، مش التكلفة: النسبة بتزيد على سعر الكاش. */
export function instalmentPrice(salePiasters: number, monthlyPct: number, months: number): number {
  if (!Number.isFinite(salePiasters) || salePiasters <= 0) return 0;
  if (!Number.isFinite(monthlyPct) || monthlyPct < 0) return 0;
  if (!Number.isInteger(months) || months < 1) return 0;
  return Math.round(salePiasters * (1 + (monthlyPct * months) / 100));
}

/** النسبة الفعلية: نسبة الصنف لو متسجلة، وإلا نسبة الإعدادات، وإلا قيمة البداية. */
export function pctOf(itemPct: number | null | undefined, settingValue: string | undefined, fallback: string): number {
  if (typeof itemPct === 'number' && Number.isInteger(itemPct) && itemPct >= 0) return itemPct;
  const raw = (settingValue ?? '').trim();
  const n = raw === '' ? NaN : Number(raw); // الإعدادات الفاضية مش صفر: ناخد قيمة البداية
  return Number.isFinite(n) && n >= 0 ? n : Number(fallback);
}

/** إجمالي التقسيط على كل السطور، وكل قسط = الإجمالي ÷ الشهور وآخر قسط بياخد فرق التقريب. */
export function splitInstalments(totalPiasters: number, months: number): number[] {
  if (!Number.isInteger(months) || months < 1) return [];
  if (!Number.isFinite(totalPiasters) || totalPiasters < 0) return [];
  // كل قسط لأقرب قرش، وآخر قسط بياخد الفرق الباقي عشان المجموع يطابق الإجمالي بالظبط
  const per = Math.round(totalPiasters / months);
  const rows = new Array(months).fill(per);
  rows[months - 1] = totalPiasters - per * (months - 1);
  return rows;
}

/** أول أجزاء التكلفة زي ما بتتكتب رقم رقم: "500" → 5، 50. شاشة الصنف القديمة كانت بتثبّت
 *  سعر الجملة على أول رقم من التكلفة (5 × النسبة بدل 500 × النسبة)، فأداة الإصلاح بتحتاج تطابق
 *  القيم دي كمان. المخرجات بالقروش، وبتستثني التكلفة كاملة (الحالة دي بتتحسب لوحدها). */
export function costPrefixes(costPiasters: number): number[] {
  if (!Number.isInteger(costPiasters) || costPiasters <= 0) return [];
  const egp = (costPiasters / 100).toString(); // 50000 → "500"، 130 → "1.3"
  const out: number[] = [];
  for (let n = 1; n < egp.length; n++) {
    const part = egp.slice(0, n);
    if (part.endsWith('.')) continue; // "1." مش رقم
    const v = Math.round(Number(part) * 100);
    if (Number.isFinite(v) && v > 0 && v < costPiasters && !out.includes(v)) out.push(v);
  }
  return out;
}

/** هل الصنف سعره محسوب من النسبة؟ الأصناف اللي سعرها اتحدد بإيد مبتتلمسش. */
export interface PriceSourceItem {
  priceSource?: string | null;
  pricePiasters: number;
  wholesalePricePiasters: number;
  marginSalePct: number | null;
  marginWholesalePct: number | null;
}

/** السعر الجديد بعد استلام بتكلفة جديدة: بيتحسب بس للأصناف اللي سعرها AUTO، وبترجّع null لو مش هيتلمس.
 *  الجملة بتتحسب لو الصنف له سعر جملة أصلاً (صفر = مفيش سعر جملة، فبيفضل صفر). */
export function autoPrice(item: PriceSourceItem, newCostPiasters: number, settings: { sale?: string; wholesale?: string }) {
  if (item.priceSource !== 'AUTO') return null;
  if (!Number.isFinite(newCostPiasters) || newCostPiasters <= 0) return null;
  const salePiasters = priceFromCost(newCostPiasters, pctOf(item.marginSalePct, settings.sale, PRICE_DEFAULTS.marginSalePct));
  const wholesalePiasters = item.wholesalePricePiasters > 0
    ? priceFromCost(newCostPiasters, pctOf(item.marginWholesalePct, settings.wholesale, PRICE_DEFAULTS.marginWholesalePct))
    : null;
  return { salePiasters, wholesalePiasters };
}
