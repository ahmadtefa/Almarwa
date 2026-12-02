import { fail } from './errors';

/** How the shop's scale prints its label: prefix + item code + a value + one check digit, 13 digits in all.
 * The value is the weight (the common case) or, when the owner switches scaleMode to 'price', the price. */
export interface ScaleCfg { prefix: string; codeLen: number; weightLen: number; decimals: number; mode: 'weight' | 'price' }

export const SCALE_DEFAULTS = { scalePrefix: '2', scaleCodeLen: '6', scaleWeightLen: '5', scaleDecimals: '3', scaleMode: 'weight' };

export function scaleCfg(m: Record<string, string | undefined>): ScaleCfg {
  return {
    prefix: m.scalePrefix ?? SCALE_DEFAULTS.scalePrefix,
    codeLen: Number(m.scaleCodeLen ?? SCALE_DEFAULTS.scaleCodeLen),
    weightLen: Number(m.scaleWeightLen ?? SCALE_DEFAULTS.scaleWeightLen),
    decimals: Number(m.scaleDecimals ?? SCALE_DEFAULTS.scaleDecimals),
    mode: m.scaleMode === 'price' ? 'price' : 'weight',
  };
}

/** The settings must describe a 13-digit label, or no scanned code could ever match them. */
export function checkScaleSettings(b: Record<string, string>, current: Record<string, string | undefined>) {
  if (b.scaleMode !== undefined && !['weight', 'price'].includes(String(b.scaleMode))) fail('نوع باركود الميزان غير صحيح.', 'اختار «وزن» أو «سعر» من شاشة الإعدادات.');
  const c = scaleCfg({ ...current, ...b });
  if (!/^\d{1,3}$/.test(c.prefix)) fail('بداية باركود الميزان غير صحيحة.', 'اكتب رقم من 1 إلى 3 أرقام. الشائع: 2.');
  if (!Number.isInteger(c.codeLen) || c.codeLen < 3 || c.codeLen > 8) fail('عدد أرقام كود الصنف غير صحيح.', 'اكتب رقم من 3 إلى 8. الشائع: 5 أو 6.');
  if (!Number.isInteger(c.weightLen) || c.weightLen < 3 || c.weightLen > 6) fail('عدد أرقام الوزن غير صحيح.', 'اكتب رقم من 3 إلى 6. الشائع: 5.');
  if (![0, 1, 2, 3].includes(c.decimals)) fail('عدد الأرقام العشرية للوزن غير صحيح.', 'اكتب 3 لو الوزن بالجرام، 2 لو بوحدات 10 جرام، 1 أو 0 لو أكبر.');
  const total = c.prefix.length + c.codeLen + c.weightLen + 1;
  if (total !== 13) fail(`الأرقام اللي كتبتها مجموعها ${total} مش 13.`, `البداية + كود الصنف + ${c.mode === 'price' ? 'السعر' : 'الوزن'} + رقم واحد للتحقق لازم يبقوا 13 رقم. عدّل واحد منهم.`);
}

/** Exactly one of weightGrams / pricePiasters is set, following the shop's scaleMode. */
export interface ScaleParsed { scaleCode: string; weightGrams?: number; pricePiasters?: number }

/** Null when the code is not shaped like this shop's scale label. The check digit is not verified: scales differ. */
export function parseScale(code: string, c: ScaleCfg): ScaleParsed | null {
  if (!/^\d{13}$/.test(code) || !code.startsWith(c.prefix) || c.prefix.length + c.codeLen + c.weightLen + 1 !== 13) return null;
  const at = c.prefix.length;
  const scaleCode = code.slice(at, at + c.codeLen);
  const raw = Number(code.slice(at + c.codeLen, at + c.codeLen + c.weightLen));
  if (c.mode === 'price') return { scaleCode, pricePiasters: raw * Math.pow(10, 2 - c.decimals) };
  return { scaleCode, weightGrams: raw * Math.pow(10, 3 - c.decimals) };
}

/** A price label carries the money, so the weight comes from the item's current kilo price. */
export function gramsForPrice(pricePiasters: number, kiloPiasters: number): number {
  if (kiloPiasters <= 0) return 0;
  return Math.round((pricePiasters * 1000) / kiloPiasters);
}
