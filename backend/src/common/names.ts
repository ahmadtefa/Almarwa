/**
 * One shared way to compare login names. A name is what the person types: Arabic is fine, spaces are fine inside it.
  * Two spellings that a keyboard or a habit can swap are the same name:
 *   أ إ آ ٱ -> ا,  ى -> ي,  no diacritics, no tatweel, no invisible direction marks,
 *   Arabic-Indic digits -> 0-9,  any kind of space (NBSP included) -> one normal space, trimmed,  lowercase.
 * ة and ه are NOT merged: they separate different names.
 * Passwords never go through this.
 */
export function normalizeName(s: string | null | undefined): string {
  return String(s ?? '')
    .replace(/[\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]/g, '')
    .replace(/[\u064B-\u065F\u0670\u0640]/g, '')
    .replace(/[\u0623\u0625\u0622\u0671]/g, '\u0627')
    .replace(/\u0649/g, '\u064A')
    .replace(/[\u0660-\u0669]/g, d => String(d.charCodeAt(0) - 0x0660))
    .replace(/[\u06F0-\u06F9]/g, d => String(d.charCodeAt(0) - 0x06F0))
    .replace(/[\s\u00A0\u1680\u2000-\u200A\u202F\u205F\u3000]+/g, ' ')
    .trim()
    .toLowerCase();
}

/** Digits only matter for a PIN: Arabic-Indic digits become 0-9, nothing else changes. */
export function latinDigits(s: string | null | undefined): string {
  return String(s ?? '').replace(/[\u0660-\u0669]/g, d => String(d.charCodeAt(0) - 0x0660)).replace(/[\u06F0-\u06F9]/g, d => String(d.charCodeAt(0) - 0x06F0));
}

/** The name as it is stored and shown: exactly what was typed, only with the spaces tidied (NBSP -> space, runs -> one, trimmed). */
export function tidyName(s: string | null | undefined): string {
  return String(s ?? '').replace(/[\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]/g, '').replace(/[\s\u00A0\u1680\u2000-\u200A\u202F\u205F\u3000]+/g, ' ').trim();
}
