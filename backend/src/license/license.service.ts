import { Injectable, Logger } from '@nestjs/common';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { existsSync, readFileSync } from 'node:fs';
import { hostname } from 'node:os';
import { join } from 'node:path';
import { PrismaService } from '../prisma.service';
import { fail } from '../common/errors';
import { buildRequestCode, KeyError, loadPublicKey, Payload, Term, verifyKey } from './key';
import { licenseStateSignatureOk, signLicenseState } from './state-signature';

export const TRIAL_DAYS = 15;
/** Set once, when an install from before signing had its licence row signed in place. */
const SIGNED_MARK = 'licenseStateSigned';
const APP_VERSION = '0.1';

export interface LicenseStatus {
  mode: 'trial' | 'licensed' | 'expired';
  daysLeft: number | null;           // null = perpetual
  seats: number;
  expiresAt: string | null;
  trialEndsAt: string | null;        // the trial's last day, so the screen shows a date and not only a count
  machineId: string;
  licenseId: string | null;
}

interface State { licenseId: string; machineId: string; startsAt: string; expiresAt: string | null; seatLimit: number; usedKeyIds: string[] }

function addMonths(d: Date, n: number) {
  const r = new Date(d);
  const day = r.getUTCDate();
  r.setUTCDate(1);
  r.setUTCMonth(r.getUTCMonth() + n);
  const last = new Date(Date.UTC(r.getUTCFullYear(), r.getUTCMonth() + 1, 0)).getUTCDate();
  r.setUTCDate(Math.min(day, last));
  return r;
}
const addTerm = (from: Date, t: Term) => (t.kind === 'DAYS' ? new Date(from.getTime() + t.days * 86400_000) : t.kind === 'MONTHS' ? addMonths(from, t.months) : null);

/**
 * Offline activation with ALM1 keys (verify only). 15-day trial before the first key.
 * Expired = read-only (guard). Public key: public-key.pem in the install folder, nothing else.
 */
@Injectable()
export class LicenseService {
  private readonly logger = new Logger(LicenseService.name);

  constructor(private db: PrismaService) {}
  private cache?: { at: number; s: LicenseStatus };

  private publicKey() {
    // test builds may point at a generated key; an installed product reads only public-key.pem
    const file = process.env.NODE_ENV === 'test' && process.env.ALMARWA_PUBLIC_KEY_FILE
      ? process.env.ALMARWA_PUBLIC_KEY_FILE : join(__dirname, '../../public-key.pem');
    return existsSync(file) ? loadPublicKey(readFileSync(file, 'utf8')) : null;
  }

  /** First 16 hex of sha256(public key DER): shows which vendor key this install trusts (public data). */
  keyFingerprint(): string | null {
    const k = this.publicKey();
    return k ? createHash('sha256').update(k.export({ type: 'spki', format: 'der' })).digest('hex').slice(0, 16).toUpperCase() : null;
  }

  private async setting(key: string, make?: () => string) {
    const r = await this.db.setting.findUnique({ where: { key } });
    if (r) return r.value;
    if (!make) return null;
    await this.db.setting.upsert({ where: { key }, create: { key, value: make() }, update: {} });
    return (await this.db.setting.findUnique({ where: { key } }))!.value;
  }
  private async installId() { return (await this.setting('machineUuid', () => randomUUID()))!; }

  /** KM-XXXX-XXXX-XXXX-XXXX, derived from host name + install id. */
  async machineId() {
    const h = createHash('sha256').update(`${hostname()}|${await this.installId()}`).digest('hex').slice(0, 16).toUpperCase();
    return `KM-${h.match(/.{4}/g)!.join('-')}`;
  }

  /**
   * The saved licence, and only when its signature still matches. A row edited by hand (a perpetual licence, or an
   * expiry pushed forward) does not count: the program reads it as no licence at all, so the shop falls back to its
   * trial and then to read-only. An install that activated before this build has a row with no signature: it is
   * signed once, in place, and from then on it must match. The one-time mark stops that door being reused.
   */
  private async state(): Promise<State | null> {
    const raw = await this.setting('licenseState');
    if (!raw) return null;
    let parsed: any;
    try {
      parsed = JSON.parse(raw);
    } catch {
      // A corrupt row is treated as no licence at all, but it is written down:
      // otherwise a shop on trial cannot tell why its licence stopped counting.
      this.logger.warn('سجل حالة الترخيص تالف ولا يمكن قراءته، فتم التعامل معه كأنه غير موجود. اكتب الترخيص من جديد من شاشة الترخيص.');
      return null;
    }
    if (parsed && parsed.v === 2 && parsed.state) {
      return licenseStateSignatureOk(parsed.state, parsed.sig) ? (parsed.state as State) : null;
    }
    if (parsed && typeof parsed === 'object' && parsed.licenseId && !(await this.setting(SIGNED_MARK))) {
      const s = parsed as State;
      await this.saveState(s);
      return s;
    }
    return null;
  }
  private async saveState(s: State) {
    const v = JSON.stringify({ v: 2, state: s, sig: signLicenseState(s) });
    await this.db.setting.upsert({ where: { key: 'licenseState' }, create: { key: 'licenseState', value: v }, update: { value: v } });
    // the door for a row with no signature is open once, for the install that was activated before this build
    await this.db.setting.upsert({ where: { key: SIGNED_MARK }, create: { key: SIGNED_MARK, value: '1' }, update: {} });
    this.cache = undefined;
  }

  /** At startup: an install from before signing gets its licence row signed now, and the door closes behind it. */
  async onModuleInit() {
    try {
      if (await this.setting(SIGNED_MARK)) return;
      const raw = await this.setting('licenseState');
      if (raw) {
        const parsed = JSON.parse(raw);
        if (parsed && parsed.licenseId && parsed.v !== 2) await this.saveState(parsed as State);
      }
      await this.db.setting.upsert({ where: { key: SIGNED_MARK }, create: { key: SIGNED_MARK, value: '1' }, update: {} });
    } catch { /* a damaged row must not stop the program from starting: the licence simply reads as absent */ }
  }

  async status(force = false): Promise<LicenseStatus> {
    if (!force && this.cache && Date.now() - this.cache.at < 30_000) return this.cache.s;
    const machineId = await this.machineId();
    const st = await this.state();
    let s: LicenseStatus;
    if (st && st.machineId === machineId) {
      const left = st.expiresAt ? Math.ceil((new Date(st.expiresAt).getTime() - Date.now()) / 86400_000) : null;
      s = { mode: left === null || left > 0 ? 'licensed' : 'expired', daysLeft: left === null ? null : Math.max(left, 0), seats: st.seatLimit, expiresAt: st.expiresAt, trialEndsAt: null, machineId, licenseId: st.licenseId };
    } else {
      const start = new Date((await this.setting('trialStart', () => new Date().toISOString()))!);
      const ends = new Date(start.getTime() + TRIAL_DAYS * 86400_000);
      const left = Math.ceil((ends.getTime() - Date.now()) / 86400_000);
      s = { mode: left > 0 ? 'trial' : 'expired', daysLeft: Math.max(left, 0), seats: 5, expiresAt: null, trialEndsAt: ends.toISOString(), machineId, licenseId: null };
    }
    this.cache = { at: Date.now(), s };
    return s;
  }

  /** The request code to send to the vendor (fresh nonce each time). */
  async requestCode() {
    return { requestCode: buildRequestCode({ v: 1, machineId: await this.machineId(), installId: await this.installId(), appVersion: APP_VERSION, requestedAt: new Date().toISOString(), nonce: randomBytes(8).toString('hex') }) };
  }

  private keyFail(e: KeyError): never {
    const m: Record<string, [string, string]> = {
      MALFORMED: ['الكود ناقص أو مش بتاع «المروه لايت».', 'الكود لازم يبدأ بـ ALM1. انسخه كامل من الرسالة من غير مسافات ناقصة.'],
      OTHER_PRODUCT: ['الكود ده لبرنامج تاني (المروه).', 'اطلب من المورّد كود «المروه لايت» يبدأ بـ ALM1.'],
      UNSUPPORTED_VERSION: ['الكود ده من إصدار أحدث من البرنامج.', 'حدّث البرنامج لآخر إصدار أو اطلب كود جديد.'],
      BAD_FIELD: ['الكود فيه بيانات غير صحيحة.', 'انسخه من تاني كامل، ولو لسه نفس المشكلة اطلب كود جديد من المورّد.'],
      NO_PUBLIC_KEY: ['التفعيل غير مجهز على النسخة دي.', 'كلّم المورّد عشان يبعتلك نسخة تثبيت فيها مفتاح التفعيل.'],
      BAD_SIGNATURE: ['الكود غير صحيح أو اتعدّل في الرسالة.', 'انسخ الكود كامل من تاني، أو اطلب كود جديد من المورّد.'],
    };
    const [what, fix] = m[e.code] ?? m.MALFORMED;
    fail(what, fix);
  }

  async activate(code: string) {
    const machineId = await this.machineId();
    let key: ReturnType<typeof verifyKey>;
    try {
      const pk = this.publicKey();
      if (!pk) throw new KeyError('no key', 'NO_PUBLIC_KEY');
      key = verifyKey(code, pk);
    } catch (e) { if (e instanceof KeyError) this.keyFail(e); throw e; }
    const st = await this.state();
    if (st?.usedKeyIds.includes(key.keyId)) fail('الكود ده اتستخدم قبل كده.', 'كل كود يتستخدم مرة واحدة. لو محتاج تجديد أو تعديل اطلب كود جديد.');
    const used = [...(st?.usedKeyIds ?? []), key.keyId];
    const now = new Date();

    if (key.type === 'ACTIVATION') {
      if (key.machineId !== machineId) fail('الكود ده لجهاز تاني.', 'ابعت للمورّد كود الطلب الظاهر في شاشة التفعيل من الجهاز ده واطلب كود جديد.');
      const exp = addTerm(now, key.term!);
      if (st && st.machineId === machineId && st.licenseId !== key.licenseId && (st.expiresAt === null || new Date(st.expiresAt) > now))
        fail('الجهاز ده عليه ترخيص شغال لحد دلوقتي.', 'استخدم كود تجديد للترخيص الحالي، أو كلّم المورّد لو عاوز تبدّل الترخيص.');
      const activeUsers = await this.db.user.count({ where: { active: true } });
      if (key.seats!.value < activeUsers) fail(`الترخيص ده لعدد ${key.seats!.value} مستخدم وعندك ${activeUsers} شغالين.`, 'عطّل المستخدمين الزيادة الأول أو اطلب ترخيص أكبر.');
      await this.saveState({ licenseId: key.licenseId, machineId, startsAt: now.toISOString(), expiresAt: exp ? exp.toISOString() : null, seatLimit: key.seats!.value, usedKeyIds: used });
    } else if (key.type === 'TRANSFER') {
      if (key.machineId !== machineId) fail('الكود ده لجهاز تاني.', 'ابعت للمورّد كود الطلب الظاهر في شاشة التفعيل من الجهاز ده واطلب كود جديد.');
      const s = key.state!;
      await this.saveState({ licenseId: key.licenseId, machineId, startsAt: s.startsAt, expiresAt: s.expiresAt, seatLimit: s.seatLimit, usedKeyIds: used });
    } else {
      if (!st || st.machineId !== machineId) fail('الجهاز ده لسه متفعلش.', 'فعّل البرنامج بكود تفعيل الأول، وبعدين استخدم كود التجديد أو المستخدمين.');
      if (st.licenseId !== key.licenseId) fail('الكود ده لترخيص تاني.', 'اتأكد إن الكود طالع لنفس العميل، أو اطلب كود جديد من المورّد.');
      if (key.type === 'RENEWAL') {
        const t = key.term!;
        const from = st.expiresAt && new Date(st.expiresAt) > now ? new Date(st.expiresAt) : now; // renewing early adds to the remaining time
        const exp = st.expiresAt === null ? null : addTerm(from, t);
        await this.saveState({ ...st, expiresAt: t.kind === 'PERPETUAL' ? null : exp ? exp.toISOString() : null, usedKeyIds: used });
      } else { // SEATS
        const g = key.seats!;
        const limit = g.mode === 'INCREASE' ? st.seatLimit + g.value : g.value;
        const activeUsers = await this.db.user.count({ where: { active: true } });
        if (limit < activeUsers) fail(`العدد الجديد (${limit}) أقل من المستخدمين الشغالين (${activeUsers}).`, 'عطّل المستخدمين الزيادة الأول.');
        await this.saveState({ ...st, seatLimit: limit, usedKeyIds: used });
      }
    }
    return this.status(true);
  }
}
