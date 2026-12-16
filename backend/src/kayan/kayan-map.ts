import { createHash } from 'node:crypto';

/**
 * Pure rules of the optional KAYAN connection: no database, no network. KAYAN counts money in
 * pounds with decimals and quantities as decimals; Lite counts piasters and whole units.
 */

/** "192.168.1.20:3000" -> "http://192.168.1.20:3000/api/v1". A full address with a path is kept. Empty = not an address. */
export function normalizeServerUrl(typed: string): string {
  let t = String(typed ?? '').trim();
  if (!t) return '';
  if (!t.includes('://')) t = `http://${t}`;
  t = t.replace(/\/+$/, '');
  try {
    const u = new URL(t);
    if (!u.hostname) return '';
    return u.pathname === '' || u.pathname === '/' ? `${t}/api/v1` : t;
  } catch { return ''; }
}

export const toPiasters = (pounds: string | number | null | undefined): number => Math.round(Number(pounds ?? 0) * 100);
export const fromPiasters = (p: number): string => (p / 100).toFixed(2);

/** The badge fingerprint KAYAN keeps: sha256("<company id>:<code>"). Lite accepts a scan that matches it. */
export function kayanBadgeHash(companyId: string, code: string): string {
  return createHash('sha256').update(`${companyId}:${code.trim()}`).digest('hex');
}

export interface LiteSaleForKayan {
  number: number;
  activityId: number;
  at: Date;
  shiftId: number;
  discountPiasters: number;
  cashPiasters: number;
  cardPiasters: number;
  changePiasters: number;
  creditPiasters: number;
  /// Lite's prices are what the customer pays, VAT inside them. The rate is
  /// taken out of the total for the printed receipt, so KAYAN has to record
  /// the same split instead of adding tax on top of the price.
  vatPct?: number;
  loyaltyPhone: string | null;
  party?: { phone: string | null } | null;
  kayanCashierId?: string | null;
  lines: Array<{ itemId: number; qty: number; unitPricePiasters: number; unitFactor: number; lineDiscountPiasters: number }>;
}

/** The day the sale belongs to, in the shop's own clock (Cairo), as yyyy-mm-dd. */
export function businessDate(at: Date, timeZone = 'Africa/Cairo'): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' }).format(at);
}

/**
 * The two instants a business day is made of: midnight in the shop's own clock (Cairo), and midnight of the day
 * after, both as real instants on the UTC line.
 *
 * `new Date(`${day}T00:00:00`)` reads the day in the server's own zone. A server whose clock is not on the shop's
 * zone (a UTC CI runner, a PC left on UTC) then looks for the day's sales in the wrong 24 hours: just after Cairo
 * midnight the window starts in the future and the returns screen comes back empty.
 */
export function businessDayWindow(day: string, timeZone = 'Africa/Cairo'): { start: Date; end: Date } {
  const start = zoneMidnight(day, timeZone);
  if (isNaN(start.getTime())) return { start, end: start };
  const nextDay = new Date(Date.parse(`${day}T00:00:00Z`) + 86400000).toISOString().slice(0, 10);
  return { start, end: zoneMidnight(nextDay, timeZone) };
}

/** Midnight in `timeZone` on `day`, as the instant it really happens (Invalid Date for an impossible day). */
function zoneMidnight(day: string, timeZone: string): Date {
  const asUtc = Date.parse(`${day}T00:00:00Z`);
  if (!Number.isFinite(asUtc)) return new Date(NaN);
  // The offset depends on the instant and the instant depends on the offset: settle it in two passes, so a day
  // that starts on the far side of a clock change still lands on its own first instant.
  let ts = asUtc - zoneOffsetMs(asUtc, timeZone);
  const settled = asUtc - zoneOffsetMs(ts, timeZone);
  if (settled !== ts) ts = settled;
  return new Date(ts);
}

/** How far `timeZone` is ahead of UTC at instant `ts`, in milliseconds. */
function zoneOffsetMs(ts: number, timeZone: string): number {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', second: '2-digit',
  }).formatToParts(new Date(ts));
  const at = (type: string) => Number(parts.find((p) => p.type === type)!.value);
  const wallClock = Date.UTC(at('year'), at('month') - 1, at('day'), at('hour'), at('minute'), at('second'));
  return wallClock - Math.floor(ts / 1000) * 1000;
}

export const saleKey = (device: string, activityId: number, number: number) => `${device}-L${activityId}-${number}`;
export const shiftKey = (device: string, activityId: number, shiftId: number) => `${device}-S${activityId}-${shiftId}`;

/**
 * What KAYAN's PosSaleDto takes for one Lite sale. Returns the lines that have no KAYAN item as `missing`:
 * such a sale is not sent (it would book a wrong invoice) and waits until the item exists in KAYAN.
 */
export function toKayanSale(
  sale: LiteSaleForKayan,
  device: string,
  kayanItemOf: (liteItemId: number) => string | undefined,
): { body?: Record<string, unknown>; missing: number[] } {
  const missing = sale.lines.filter(l => !kayanItemOf(l.itemId)).map(l => l.itemId);
  if (missing.length) return { missing: [...new Set(missing)] };
  const phone = sale.loyaltyPhone || sale.party?.phone || null;
  const kept = sale.cashPiasters - sale.changePiasters; // cash that stays in the drawer
  const body: Record<string, unknown> = {
    clientKey: saleKey(device, sale.activityId, sale.number),
    receiptNumber: String(sale.number),
    invoiceDate: businessDate(sale.at),
    soldAt: sale.at.toISOString(),
    lines: sale.lines.map(l => {
      // Lite prices and counts in the selling unit; KAYAN takes base units, so the same money comes out.
      const f = l.unitFactor > 0 ? l.unitFactor : 1;
      const line: Record<string, unknown> = {
        itemId: kayanItemOf(l.itemId),
        quantity: String(l.qty * f),
        unitPrice: (l.unitPricePiasters / f / 100).toFixed(4),
      };
      // The rate travels with the line so KAYAN can take the tax back out of
      // the price instead of charging it a second time. A shop that is not
      // registered for VAT sends nothing, and its invoices stay as they were.
      if ((sale.vatPct ?? 0) > 0) line.taxRate = String(sale.vatPct);
      if (l.lineDiscountPiasters > 0) line.discountAmount = fromPiasters(l.lineDiscountPiasters);
      return line;
    }),
    cashAmount: fromPiasters(Math.max(0, kept)),
    cardAmount: fromPiasters(sale.cardPiasters),
  };
  if ((sale.vatPct ?? 0) > 0) body.pricesIncludeTax = true;
  if (sale.discountPiasters > 0) { body.discountType = 'AMOUNT'; body.discountAmount = fromPiasters(sale.discountPiasters); }
  if (sale.creditPiasters > 0) body.creditAmount = fromPiasters(sale.creditPiasters);
  if (phone) body.customerPhone = phone;
  if (sale.kayanCashierId) body.cashierUserId = sale.kayanCashierId;
  body.shiftId = shiftKey(device, sale.activityId, sale.shiftId);
  return { body, missing: [] };
}

/** A return's own key, and the sale's key it belongs to: the office finds the invoice by that one. */
export const returnKey = (device: string, activityId: number, number: number) => `${device}-R${activityId}-${number}`;

export interface LiteReturnForKayan {
  number: number;
  activityId: number;
  returnedAt: Date | null;
  at: Date;
  /// The receipt number of the sale being returned.
  originalNumber: number;
  refundCashPiasters: number;
  refundCardPiasters: number;
  lines: Array<{ itemId: number; qty: number; unitFactor: number }>;
}

/**
 * What KAYAN's PosReturnDto takes for one Lite return. Quantities travel in
 * base units, exactly as a sale sends them, so the office matches them to the
 * invoice lines it made from that sale. The cash handed back travels with the
 * return: the office pays it out of the till's drawer as a voucher.
 */
export function toKayanReturn(
  ret: LiteReturnForKayan,
  device: string,
  kayanItemOf: (liteItemId: number) => string | undefined,
): { body?: Record<string, unknown>; missing: number[] } {
  const missing = ret.lines.filter(l => !kayanItemOf(l.itemId)).map(l => l.itemId);
  if (missing.length) return { missing: [...new Set(missing)] };
  const body: Record<string, unknown> = {
    clientKey: returnKey(device, ret.activityId, ret.number),
    saleClientKey: saleKey(device, ret.activityId, ret.originalNumber),
    returnedAt: (ret.returnedAt ?? ret.at).toISOString(),
    lines: ret.lines.map(l => ({
      itemId: kayanItemOf(l.itemId),
      quantity: String(l.qty * (l.unitFactor > 0 ? l.unitFactor : 1)),
    })),
  };
  if (ret.refundCashPiasters > 0) body.cashAmount = fromPiasters(ret.refundCashPiasters);
  if (ret.refundCardPiasters > 0) body.cardAmount = fromPiasters(ret.refundCardPiasters);
  return { body, missing: [] };
}

/** One line for the screen when KAYAN's value replaced a different local one. */
export function overwriteNote(name: string, what: string, was: string, now: string): string {
  return `«${name}»: ${what} كان ${was} في لايت واتغيّر لـ ${now} لأن المروه هو الأساس.`;
}
