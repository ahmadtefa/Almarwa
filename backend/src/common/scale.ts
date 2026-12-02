import { fail } from './errors';

/** How the shop's scale prints its label: prefix + item code + weight + one check digit, 13 digits in all. */
export interface ScaleCfg { prefix: string; codeLen: number; weightLen: number; decimals: number }

export const SCALE_DEFAULTS = { scalePrefix: '2', scaleCodeLen: '6', scaleWeightLen: '5', scaleDecimals: '3' };

export function scaleCfg(m: Record<string, string | undefined>): ScaleCfg {
  return {
    prefix: m.scalePrefix ?? SCALE_DEFAULTS.scalePrefix,
    codeLen: Number(m.scaleCodeLen ?? SCALE_DEFAULTS.scaleCodeLen),
    weightLen: Number(m.scaleWeightLen ?? SCALE_DEFAULTS.scaleWeightLen),
    decimals: Number(m.scaleDecimals ?? SCALE_DEFAULTS.scaleDecimals),
  };
}

/** The settings must describe a 13-digit label, or no scanned code could ever match them. */
export function checkScaleSettings(b: Record<string, string>, current: Record<string, string | undefined>) {
  const c = scaleCfg({ ...current, ...b });
  if (!/^\d{1,3}$/.test(c.prefix)) fail('بداية باركود الميزان غير صحيحة.', 'اكتب رقم من 1 إلى 3 أرقام. الشائع: 2.');
  if (!Number.isInteger(c.codeLen) || c.codeLen < 3 || c.codeLen > 8) fail('عدد أرقام كود الصنف غير صحيح.', 'اكتب رقم من 3 إلى 8. الشائع: 5 أو 6.');
  if (!Number.isInteger(c.weightLen) || c.weightLen < 3 || c.weightLen > 6) fail('عدد أرقام الوزن غير صحيح.', 'اكتب رقم من 3 إلى 6. الشائع: 5.');
  if (![0, 1, 2, 3].includes(c.decimals)) fail('عدد الأرقام العشرية للوزن غير صحيح.', 'اكتب 3 لو الوزن بالجرام، 2 لو بوحدات 10 جرام، 1 أو 0 لو أكبر.');
  const total = c.prefix.length + c.codeLen + c.weightLen + 1;
  if (total !== 13) fail(`الأرقام اللي كتبتها مجموعها ${total} مش 13.`, 'البداية + كود الصنف + الوزن + رقم واحد للتحقق لازم يبقوا 13 رقم. عدّل واحد منهم.');
}

export interface ScaleParsed { scaleCode: string; weightGrams: number }

/** Null when the code is not shaped like this shop's scale label. The check digit is not verified: scales differ. */
export function parseScale(code: string, c: ScaleCfg): ScaleParsed | null {
  if (!/^\d{13}$/.test(code) || !code.startsWith(c.prefix) || c.prefix.length + c.codeLen + c.weightLen + 1 !== 13) return null;
  const at = c.prefix.length;
  const scaleCode = code.slice(at, at + c.codeLen);
  const raw = Number(code.slice(at + c.codeLen, at + c.codeLen + c.weightLen));
  return { scaleCode, weightGrams: raw * Math.pow(10, 3 - c.decimals) };
}
