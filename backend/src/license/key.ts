import { createHash, createPublicKey, KeyObject, verify as verifySignature } from 'node:crypto';

/**
 * Almarwa licence key, verify-only. Same scheme and the same vendor keypair as KAYAN, with its own prefix:
 *
 *     ALM1.<base64url(payload JSON)>.<base64url(Ed25519 signature)>
 *
 * The signature covers the literal text `ALM1.<payload>`. The product holds only the public key
 * (public-key.pem next to the backend, written by the Setup build) and has no secret.
 * KAYAN keys (KYN1./KYN2.) are refused by format before any signature check. The signature covers the
 * prefix text, so a KAYAN key re-labelled ALM1 fails the signature: neither product accepts the other's keys.
 */
export const KEY_PREFIX = 'ALM1';
export const REQUEST_PREFIX = 'ALMREQ1';
export type KeyType = 'ACTIVATION' | 'RENEWAL' | 'SEATS' | 'TRANSFER';
const TYPES: KeyType[] = ['ACTIVATION', 'RENEWAL', 'SEATS', 'TRANSFER'];

export type Term = { kind: 'MONTHS'; months: number } | { kind: 'DAYS'; days: number } | { kind: 'PERPETUAL' };
export type SeatGrant = { mode: 'INCREASE' | 'CAP' | 'PRESERVE'; value: number };

export interface Payload {
  v: 1;
  keyId: string;
  type: KeyType;
  licenseId: string;
  machineId: string | null;
  issuedAt: string;
  term: Term | null;
  seats: SeatGrant | null;
  state?: { expiresAt: string | null; seatLimit: number; seatsUsed: number; startsAt: string; issuedAt: string } | null;
  note?: string | null;
}

export type KeyErrorCode = 'MALFORMED' | 'UNSUPPORTED_VERSION' | 'BAD_FIELD' | 'NO_PUBLIC_KEY' | 'BAD_SIGNATURE' | 'OTHER_PRODUCT';
export class KeyError extends Error {
  constructor(message: string, readonly code: KeyErrorCode) { super(message); }
}

const ID = /^[0-9a-zA-Z][0-9a-zA-Z._:-]{7,63}$/;
const MACHINE_ID = /^[A-Za-z0-9][A-Za-z0-9._:-]{7,95}$/;
const b64d = (v: string) => Buffer.from(v, 'base64url');

function term(v: any): Term | null {
  if (v === null || v === undefined) return null;
  if (typeof v !== 'object') throw new KeyError('term', 'BAD_FIELD');
  if (v.kind === 'PERPETUAL') return { kind: 'PERPETUAL' };
  if (v.kind === 'MONTHS' && Number.isInteger(v.months) && v.months >= 1 && v.months <= 1200) return { kind: 'MONTHS', months: v.months };
  if (v.kind === 'DAYS' && Number.isInteger(v.days) && v.days >= 1 && v.days <= 366) return { kind: 'DAYS', days: v.days };
  throw new KeyError('term', 'BAD_FIELD');
}
function seats(v: any): SeatGrant | null {
  if (v === null || v === undefined) return null;
  if (typeof v !== 'object' || !['INCREASE', 'CAP', 'PRESERVE'].includes(v.mode) || !Number.isInteger(v.value) || v.value < 0 || v.value > 100000)
    throw new KeyError('seats', 'BAD_FIELD');
  if (v.mode !== 'PRESERVE' && v.value < 1) throw new KeyError('seats', 'BAD_FIELD');
  return { mode: v.mode, value: v.value };
}

export function readPayload(raw: any): Payload {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) throw new KeyError('payload', 'MALFORMED');
  if (raw.v !== 1) throw new KeyError('version', 'UNSUPPORTED_VERSION');
  if (!TYPES.includes(raw.type)) throw new KeyError('type', 'BAD_FIELD');
  if (typeof raw.keyId !== 'string' || !ID.test(raw.keyId)) throw new KeyError('keyId', 'BAD_FIELD');
  if (typeof raw.licenseId !== 'string' || !ID.test(raw.licenseId)) throw new KeyError('licenseId', 'BAD_FIELD');
  let machineId: string | null = null;
  if (raw.machineId !== null && raw.machineId !== undefined) {
    if (typeof raw.machineId !== 'string' || !MACHINE_ID.test(raw.machineId)) throw new KeyError('machineId', 'BAD_FIELD');
    machineId = raw.machineId;
  }
  const issued = new Date(String(raw.issuedAt ?? ''));
  if (Number.isNaN(issued.getTime())) throw new KeyError('issuedAt', 'BAD_FIELD');
  const t = term(raw.term), s = seats(raw.seats);
  let state: Payload['state'] = null;
  if (raw.state) {
    const st = raw.state;
    const exp = st.expiresAt === null || st.expiresAt === undefined ? null : new Date(String(st.expiresAt));
    const startsAt = new Date(String(st.startsAt ?? '')), stIssued = new Date(String(st.issuedAt ?? ''));
    if ((exp && Number.isNaN(exp.getTime())) || Number.isNaN(startsAt.getTime()) || Number.isNaN(stIssued.getTime())
        || !Number.isInteger(st.seatLimit) || st.seatLimit < 0 || !Number.isInteger(st.seatsUsed ?? 0) || (st.seatsUsed ?? 0) < 0)
      throw new KeyError('state', 'BAD_FIELD');
    state = { expiresAt: exp ? exp.toISOString() : null, seatLimit: st.seatLimit, seatsUsed: st.seatsUsed ?? 0, startsAt: startsAt.toISOString(), issuedAt: stIssued.toISOString() };
  }
  // type rules (same as the generator)
  if (raw.type === 'ACTIVATION' && (!machineId || !t || !s || s.mode === 'PRESERVE')) throw new KeyError('activation', 'BAD_FIELD');
  if (raw.type === 'RENEWAL' && (!t || (s && s.mode !== 'PRESERVE'))) throw new KeyError('renewal', 'BAD_FIELD');
  if (raw.type === 'SEATS' && (!s || s.mode === 'PRESERVE' || t)) throw new KeyError('seats key', 'BAD_FIELD');
  if (raw.type === 'TRANSFER' && (!machineId || !state)) throw new KeyError('transfer', 'BAD_FIELD');
  return { v: 1, keyId: raw.keyId, type: raw.type, licenseId: raw.licenseId, machineId, issuedAt: issued.toISOString(), term: t, seats: s, state, note: raw.note ? String(raw.note).slice(0, 300) : null };
}

/** Reads a public key, never a private one. */
export function loadPublicKey(text: string): KeyObject {
  const t = (text ?? '').trim();
  if (!t) throw new KeyError('no key', 'NO_PUBLIC_KEY');
  if (/PRIVATE KEY/.test(t)) throw new KeyError('private key refused', 'NO_PUBLIC_KEY');
  try {
    const k = createPublicKey({ key: t, format: 'pem' });
    if (k.type !== 'public' || k.asymmetricKeyType !== 'ed25519') throw new Error('type');
    return k;
  } catch { throw new KeyError('unreadable public key', 'NO_PUBLIC_KEY'); }
}

export function verifyKey(key: string, publicKey: KeyObject): Payload {
  const text = String(key ?? '').replace(/\s+/g, '');
  if (!text) throw new KeyError('empty', 'MALFORMED');
  const parts = text.split('.');
  if (parts.length === 3 && /^KYN\d$/.test(parts[0])) throw new KeyError('other product', 'OTHER_PRODUCT');
  if (parts.length !== 3 || parts[0] !== KEY_PREFIX) throw new KeyError('format', 'MALFORMED');
  let payload: Payload;
  try { payload = readPayload(JSON.parse(b64d(parts[1]).toString('utf8'))); }
  catch (e) { if (e instanceof KeyError) throw e; throw new KeyError('unreadable', 'MALFORMED'); }
  let ok = false;
  try { ok = verifySignature(null, Buffer.from(`${parts[0]}.${parts[1]}`, 'utf8'), publicKey, b64d(parts[2])); } catch { ok = false; }
  if (!ok) throw new KeyError('signature', 'BAD_SIGNATURE');
  return payload;
}

export interface ActivationRequest { v: 1; machineId: string; installId: string; appVersion: string; requestedAt: string; nonce: string }

/** What the customer sends to the vendor (no secret): same shape as KAYAN's request code. */
export function buildRequestCode(r: ActivationRequest): string {
  const body = Buffer.from(JSON.stringify(r)).toString('base64url');
  const check = createHash('sha256').update(`${REQUEST_PREFIX}.${body}`).digest('base64url').slice(0, 10);
  return `${REQUEST_PREFIX}.${body}.${check}`;
}
