import { Prisma } from '@prisma/client';
import { activityId as act } from './activity-context';

/**
 * Searching by name: the cashier types what he hears, not what the owner typed.
 * These are the same word for search: أ إ آ ا, ى ي, ة ه, with or without tashkeel or tatweel, Arabic-Indic digits and 0-9,
 * any case, any run of spaces. (Login names keep ة and ه apart; search does not, because «مكرونه» must find «مكرونة».)
 * The same folding is done in JS for the typed text and in SQL for the stored name, so both sides always agree.
 */
const FROM = 'أإآٱىة٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹';
const TO = 'ااااي' + 'ه' + '01234567890123456789';
const MARKS_RE = /[\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF\u064B-\u065F\u0670\u0640]/g;

/** Arabic-Indic digits (٠-٩ and ۰-۹) to 0-9, nothing else changes. Used for barcodes and phone numbers typed in a search box. */
export function digitsLatin(s: string): string {
  return String(s ?? '').replace(/[\u0660-\u0669]/g, d => String(d.charCodeAt(0) - 0x0660)).replace(/[\u06F0-\u06F9]/g, d => String(d.charCodeAt(0) - 0x06F0));
}

export function searchKey(s: string | null | undefined): string {
  let out = '';
  for (const ch of String(s ?? '').replace(MARKS_RE, '')) {
    const i = FROM.indexOf(ch);
    out += i >= 0 ? TO[i] : ch;
  }
  return out.replace(/[\s\u00A0\u1680\u2000-\u200A\u202F\u205F\u3000]+/g, ' ').trim().toLowerCase();
}

/** Ids of the active rows of this activity whose name contains the typed text, after folding both sides. */
export async function idsByNameKey(db: { $queryRaw: any }, table: 'Item' | 'Party', q: string): Promise<number[]> {
  const key = searchKey(q);
  if (!key) return [];
  const marks = '[\\u200B-\\u200F\\u202A-\\u202E\\u2066-\\u2069\\uFEFF\\u064B-\\u065F\\u0670\\u0640]';
  const tbl = table === 'Item' ? Prisma.sql`"Item"` : Prisma.sql`"Party"`;
  const rows = await db.$queryRaw(Prisma.sql`SELECT id FROM ${tbl} WHERE "activityId" = ${act()} AND active
    AND position(${key} in lower(regexp_replace(translate(regexp_replace(name, ${marks}, '', 'g'), ${FROM}, ${TO}), '\\s+', ' ', 'g'))) > 0`) as { id: number }[];
  return rows.map(r => r.id);
}
