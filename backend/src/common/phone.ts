/**
 * One shape for an Egyptian mobile number, whatever the cashier types:
 * 01012345678, 0101 234 5678, +201012345678, 00201012345678, 1012345678 all become 01012345678.
 * Returns null when it is not a mobile number, so the caller can say so instead of storing junk.
 */
export function normalisePhone(raw?: string | null): string | null {
  if (raw === null || raw === undefined) return null;
  let d = String(raw).replace(/[^\d]/g, '');
  if (!d) return null;
  if (d.startsWith('0020')) d = d.slice(4);
  else if (d.startsWith('20') && d.length === 12) d = d.slice(2);
  if (d.length === 10 && d.startsWith('1')) d = `0${d}`;
  return /^01\d{9}$/.test(d) ? d : null;
}
