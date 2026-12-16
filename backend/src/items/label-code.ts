import { randomInt } from 'node:crypto';

/**
 * The barcode the program prints on a label for an item that has none.
 *
 * Rules, and each one is here for a reason:
 * - the length is the shop's setting (6, 8 or 13 digits);
 * - the first digit is never the first digit of the scale prefix, so a printed label can never be read as a
 *   scale label and land on a different, weighed item;
 * - a 13-digit code (allowed, because some shops want the short EAN look) still never starts with the scale
 *   prefix, which is the only way a code can be read as a scale label;
 * - the code is checked against every item and carton barcode before it is used.
 */
export const LABEL_CODE_LENS = [6, 8, 13];

/** The digits a printed code may start with: anything but the scale prefix's first digit. */
export function firstDigitsFor(prefix: string): string[] {
  const bad = (prefix || '2')[0];
  return ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9'].filter((d) => d !== bad);
}

/** A free code of the wanted length, or null when no free one turned up (the caller says so in Arabic). */
export async function labelCode(
  len: number,
  prefix: string,
  taken: (code: string) => Promise<boolean>,
  rand: (max: number) => number = randomInt,
): Promise<string | null> {
  if (!LABEL_CODE_LENS.includes(len)) return null;
  const firsts = firstDigitsFor(prefix);
  for (let attempt = 0; attempt < 30; attempt++) {
    let code = firsts[rand(firsts.length)];
    for (let i = 1; i < len; i++) code += String(rand(10));
    if (await taken(code)) continue;
    return code;
  }
  return null;
}
