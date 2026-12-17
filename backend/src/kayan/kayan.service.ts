import { ConflictException, Injectable, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { randomBytes } from 'node:crypto';
import * as bcrypt from 'bcryptjs';
import { PrismaService } from '../prisma.service';
import { fail } from '../common/errors';
import { audit } from '../common/audit';
import { activityId, runInActivity } from '../common/activity-context';
import { normalizeServerUrl, overwriteNote, returnKey, toKayanReturn, toKayanSale, toPiasters } from './kayan-map';
import { PairedText } from './paired-texts';

/** Settings keys. All of them empty = Lite is not connected and behaves exactly as it always did. */
const K = {
  server: 'kayanServer', device: 'kayanDevice', user: 'kayanUser', pass: 'kayanPass', activity: 'kayanActivity',
  company: 'kayanCompanyId', lastSync: 'kayanLastSync', lastError: 'kayanLastError', lastSaleId: 'kayanLastSaleId',
  overwrites: 'kayanOverwrites', connected: 'kayanConnected', lastReturnId: 'kayanLastReturnId',
  serverVersion: 'kayanServerVersion', minClientVersion: 'kayanMinClientVersion', lastRefresh: 'kayanLastRefresh',
  rev: 'kayanRev', fullAt: 'kayanFullAt',
  warehouses: 'kayanWarehouses', companyStores: 'kayanCompanyStores', mergePending: 'kayanMergePending', notices: 'kayanNotices',
  lastTryAt: 'kayanLastTryAt', lastFullSync: 'kayanLastFullSync', failStreak: 'kayanFailStreak',
  companyCode: 'kayanCompanyCode', needCompanyCode: 'kayanNeedCompanyCode',
} as const;

/**
 * The office answers a failed sign-in in English. The till says the same thing
 * in Arabic, with what the manager can do about it, and only for the answers
 * the till actually receives; anything else is passed through as it came.
 */
const ARABIC_OFFICE: [RegExp, string][] = [
  [/more than one company/i, 'المروه فيه أكتر من شركة، فمحتاج كود الشركة مرة واحدة. هاته من إعدادات الشركات في المروه واكتبه في «كود الشركة».'],
  [/invalid username or password/i, 'المروه رفض اسم المستخدم أو كلمة المرور بتاعة الجهاز. الغي الاقتران واقترن تاني بكود جديد من شاشة أجهزة نقاط البيع في المروه.'],
  [/invalid or expired refresh token/i, 'جلسة الجهاز في المروه انتهت. اضغط «إرسال الآن»، ولو فضلت الرسالة الغي الاقتران واقترن تاني بكود جديد.'],
  [/inactive or unavailable|account is inactive/i, 'حساب الجهاز في المروه موقوف. راجع حالة الجهاز في شاشة أجهزة نقاط البيع في المروه.'],
  [/too many requests/i, 'محاولات كتير على المروه. استنى شوية وجرّب تاني.'],
];

export function arabicOfficeError(message: string): string {
  for (const [re, ar] of ARABIC_OFFICE) if (re.test(message)) return ar;
  return message;
}

/// The till reads the office every 30 seconds; it sends on the queue's own
/// cadence (710 row 38), never on the read cycle. The two are separate so a
/// read can never start a posting, and a posting can never be delayed by one.
const REFRESH_MS = 10_000;
const PUSH_TICK_MS = 2_000;
const PUSH_BACKOFF_SECONDS = [5, 15, 45, 120];
const PUSH_SLOW_SECONDS = 30 * 60;
/// How often the whole catalogue is read even when the office says nothing
/// changed. The change feed covers items, stock, customers, accounts and
/// grants; it does not carry the cashiers, the warehouse list or the office's
/// version, so those are refreshed on this slower clock instead of being left
/// to a feed that never mentions them.
const FULL_EVERY_MS = 60_000;
const PUSH_MAX_TRIES = 8;

/** One line of the office's answer to a batch: what became of one client key. */
type AnswerRow = {
  clientKey: string;
  status?: string;
  invoiceNumber?: string | null;
  returnNumber?: string | null;
  reason?: string | null;
  message?: string | null;
  /// The balance of the till's warehouse for every item the sale touched,
  /// once the office booked it.
  stock?: Array<{ itemId: string; quantity: string }>;
};

const BATCH = 50;

/**
 * The optional link to a KAYAN server. Rules, in code:
 *  - Not paired: nothing here runs and nothing about Lite changes.
 *  - Paired: items and prices come from KAYAN (Lite's copy is for selling offline and is refreshed, never the authority);
 *    a local value that KAYAN replaces is written to the overwrite list the screen shows. Sales are Lite's own until KAYAN
 *    answers SYNCED, then the invoice is KAYAN's.
 *  - Nothing here may fail a sale or stop Lite opening: every network problem is recorded and retried.
 *  - Unlinking forgets the connection and keeps every local item, user and sale.
 */
/**
 * The office's other stores and the balance of each item on their shelves, in the shape the till shows. Empty and
 * `can: false` unless the office said this user may look.
 */
export function companyStoresOf(boot: any): { can: boolean; stores: any[] } {
  if (boot?.canSeeCompanyWarehouses !== true) return { can: false, stores: [] };
  const items = new Map<string, any>((boot.items ?? []).map((k: any) => [String(k.id), k]));
  const lines = new Map<string, any[]>();
  for (const row of boot.companyWarehouseStock ?? []) {
    const k = items.get(String(row.itemId));
    const list = lines.get(String(row.warehouseId)) ?? [];
    list.push({ code: String(k?.code ?? ''), name: String(k?.nameAr ?? ''), quantity: Number(row.quantity) || 0 });
    lines.set(String(row.warehouseId), list);
  }
  const stores = (boot.companyWarehouses ?? []).map((w: any) => ({
    id: String(w.id), code: String(w.code ?? ''), name: String(w.nameAr || w.code || w.id), isActive: w.isActive !== false,
    lines: (lines.get(String(w.id)) ?? []).sort((a, b) => a.code.localeCompare(b.code)),
  }));
  return { can: true, stores };
}

@Injectable()
export class KayanService implements OnModuleInit, OnModuleDestroy {
  constructor(private db: PrismaService) {}
  private timer?: NodeJS.Timeout;
  private pushTimer?: NodeJS.Timeout;
  private busy = false;
  private access = '';
  /** For tests: replace the network. */
  fetcher: typeof fetch = (...a) => fetch(...a);

  /** The last call to the office did not get through. Cleared by the next one that does. */
  private offline = false;
  /** A sale or a return arrived while a send was already running. */
  private nudgePending = false;

  /**
   * Sends whatever waits, now, without the queue's own backoff: a sale just made, a return just recorded,
   * or a connection that has just come back. One run at a time, and it never throws.
   */
  nudge() {
    // KAYAN_SYNC=off is the till's switch for «no automatic sending»: the timers already honour it, and a till with
    // automatic sending off still sends when someone asks it to.
    if (process.env.KAYAN_SYNC === 'off') return;
    // a sale recorded while a send is already running must not be lost: it goes as soon as that one ends
    if (this.busy) { this.nudgePending = true; return; }
    void this.pushIfDue(true)
      .catch((e: any) => this.trace(`nudge failed: ${e?.message ?? e}`))
      .finally(() => { if (this.nudgePending) { this.nudgePending = false; this.nudge(); } });
  }

  onModuleInit() {
    if (process.env.NODE_ENV === 'test' || process.env.KAYAN_SYNC === 'off') return;
    // Read every 30 seconds: prices, items and the shop store's balance.
    this.timer = setInterval(() => { void this.refresh().catch((e: any) => this.trace(`read failed: ${e?.message ?? e}`)); }, REFRESH_MS);
    this.timer.unref?.();
    // Send on the queue's own backoff, checked every 5 seconds.
    this.pushTimer = setInterval(() => { void this.pushIfDue().catch((e: any) => this.trace(`tick failed: ${e?.message ?? e}`)); }, PUSH_TICK_MS);
    this.pushTimer.unref?.();
  }
  onModuleDestroy() {
    if (this.timer) clearInterval(this.timer);
    if (this.pushTimer) clearInterval(this.pushTimer);
  }

  private async get(key: string): Promise<string> { return (await this.db.setting.findUnique({ where: { key } }))?.value ?? ''; }
  private async put(key: string, value: string) { await this.db.setting.upsert({ where: { key }, update: { value }, create: { key, value } }); }

  /**
   * One line in the operation log: what was sent, what became of it, and the office's own reason. The log is a
   * window on the last few days of work, not a file that grows for ever, so it keeps the newest 500 lines.
   */
  /// One way to answer "which Kayan item is this Lite item?": the mirror map
  /// first, then the barcode, then the item code. The sales push and the returns
  /// push used to carry a copy of this each.
  private itemResolver(
    ownItems: Array<{ id: number; barcode: string | null; code: string | null }>,
    kayanOf: Map<number, string>,
    kayanByBarcode: Map<string, string>,
    kayanByCode: Map<string, string>,
  ): (liteItemId: number) => string | undefined {
    const barcodeOf = new Map(ownItems.map(i => [i.id, i.barcode]));
    const codeOf = new Map(ownItems.map(i => [i.id, i.code]));
    return (liteItemId: number) => {
      const known = kayanOf.get(liteItemId);
      if (known) return known;
      const barcode = barcodeOf.get(liteItemId);
      const byBarcode = barcode ? kayanByBarcode.get(barcode) : undefined;
      if (byBarcode) return byBarcode;
      const code = codeOf.get(liteItemId);
      return code ? kayanByCode.get(code) : undefined;
    };
  }

  private async logOp(act: number, kind: 'sale' | 'return' | 'count' | 'conn' | 'full', ref: number | string | null, status: 'ok' | 'sent' | 'failed', reason?: string | null, message?: string | null) {
    if (!act) return;
    try {
      const row = await this.db.kayanOp.create({ data: { activityId: act, kind, ref: ref == null ? null : String(ref), status, reason: reason ?? null, message: message ? message.slice(0, 300) : null } });
      if (row.id % 25 === 0) await this.db.kayanOp.deleteMany({ where: { activityId: act, id: { lt: row.id - 500 } } });
    } catch (e: any) {
      this.trace(`log write failed: ${e?.message ?? e}`);
    }
  }

  async configured(): Promise<boolean> { return (await this.get(K.server)) !== ''; }

  /// Paired = the office knows this device (409 row 73: the device sells only
  /// while it is paired; being offline is not the same as being unpaired).
  async paired(): Promise<boolean> { return (await this.configured()) && (await this.get(K.device)) !== ''; }

  /**
   * While paired the office owns the catalogue: an edit from the till is
   * refused with the words the owner's scenarios name, never silently
   * dropped. Standalone Lite is untouched by this.
   */
  async refusePaired(what: 'priceEdit' | 'addItem' | 'removeItem'): Promise<void> {
    if (!(await this.paired())) return;
    throw new ConflictException(PairedText[what]);
  }

  // ───────────────────────────────────────────────────────────── network ──

  private async call(method: string, path: string, body?: unknown, auth = true): Promise<any> {
    const base = await this.get(K.server);
    const run = async () => {
      let res: any;
      try {
        res = await this.fetcher(`${base}${path}`, {
          method,
          headers: { 'content-type': 'application/json', ...(auth && this.access ? { authorization: `Bearer ${this.access}` } : {}) },
          body: body === undefined ? undefined : JSON.stringify(body),
          signal: AbortSignal.timeout(15_000),
        });
      } catch (e) {
        // the office is unreachable: remember it, so the moment it answers again the queue goes at once
        this.offline = true;
        throw e;
      }
      this.offline = false;
      const text = await res.text();
      let json: any = null;
      try { json = text ? JSON.parse(text) : null; } catch { /* not json */ }
      return { status: res.status, json };
    };
    let r = await run();
    if (r.status === 401 && auth) { await this.login(); r = await run(); }
    // The office can stop recognising this device (409 row 73). The till then
    // stops selling with the owner's words (scenario 5.6) until the office
    // accepts it again - being offline never does this, only the office does.
    const code = String(r.json?.code ?? '');
    if (r.status === 403 && /DEVICE/i.test(code)) await this.put('kayanDeviceRevoked', '1');
    else if (r.status < 400 && path === '/pos/bootstrap') await this.put('kayanDeviceRevoked', '');
    if (r.status >= 400) {
      const msg = (Array.isArray(r.json?.message) ? r.json.message.join(' ') : r.json?.message) ?? `HTTP ${r.status}`;
      throw Object.assign(new Error(arabicOfficeError(String(msg))), { status: r.status, code: r.json?.code });
    }
    return r.json;
  }

  private async login() {
    const user = await this.get(K.user), pass = await this.get(K.pass), company = await this.get(K.companyCode);
    const body: Record<string, string> = { username: user, password: pass };
    // an office that holds one company needs nothing; one that holds several asks for the code once
    if (company) body.companyCode = company;
    let r: any;
    try {
      r = await this.call('POST', '/auth/login', body, false);
    } catch (e: any) {
      if (e?.code === 'LOGIN_COMPANY_CODE_REQUIRED') await this.put(K.needCompanyCode, '1');
      throw e;
    }
    if (typeof r?.accessToken !== 'string') throw new Error('السيرفر لم يعطِ جلسة دخول.');
    await this.put(K.needCompanyCode, '');
    this.access = r.accessToken;
  }

  // ─────────────────────────────────────────────────────────────── pair ──

  /** One-time pairing with the code the administrator read off KAYAN's devices screen. Saves nothing if it fails. */
  async pair(server: string, deviceCode: string, pairingCode: string, companyCode = '') {
    const url = normalizeServerUrl(server);
    if (!url) fail('عنوان السيرفر غير صحيح.', 'اكتب العنوان زي 192.168.1.20:3000.');
    if (!String(deviceCode ?? '').trim() || !String(pairingCode ?? '').trim()) fail('كود الجهاز وكود التهيئة مطلوبين.', 'خدهم من شاشة أجهزة نقاط البيع في المروه.');
    // typed once on the pairing screen, kept with the connection settings: an office with several companies refuses a sign-in without it
    const company = String(companyCode ?? '').trim().toUpperCase();
    if (company && !/^[A-Z0-9._-]{2,20}$/.test(company)) fail('كود الشركة غلط.', 'الكود حروف وأرقام زي ما هو في إعدادات الشركات في المروه.');
    await this.put(K.companyCode, company);
    await this.put(K.needCompanyCode, '');
    const prev = await this.get(K.server);
    await this.put(K.server, url);
    this.access = '';
    let paired: any;
    try {
      paired = await this.call('POST', '/pos/pair', { deviceCode: String(deviceCode).trim().toUpperCase(), pairingCode: String(pairingCode).trim() }, false);
    } catch (e: any) {
      await this.put(K.server, prev);
      if (e?.status === 429) fail('محاولات كتير.', 'استنى ربع ساعة واطلب كود جديد من المروه.');
      if (e?.status) fail('كود التهيئة غلط أو انتهت صلاحيته.', 'اطلب كود جديد من شاشة الأجهزة في المروه.');
      fail('مش قادر أوصل لسيرفر المروه.', 'اتأكد من العنوان ومن الشبكة.');
    }
    await this.put(K.device, String(paired.deviceCode ?? paired.device?.code ?? deviceCode).trim().toUpperCase());
    await this.put(K.user, String(paired.username));
    await this.put(K.pass, String(paired.password));
    await this.put(K.activity, String(activityId()));
    // only sales made from now on are sent: what was sold before stays Lite's own
    const last = await this.db.sale.findFirst({ orderBy: { id: 'desc' }, select: { id: true } });
    await this.put(K.lastSaleId, String(last?.id ?? 0));
    await this.put(K.lastReturnId, String(last?.id ?? 0));
    await this.put(K.overwrites, '[]');
    await this.put(K.lastError, '');
    await audit(this.db, { action: 'kayan_pair', detail: `ربط لايت بسيرفر المروه (${url})` });
    await this.sync();
    return this.status();
  }

  /** Forget the connection. Local items, users and sales stay exactly as they are. */
  async unpair() {
    // Owner decision (1069): the link is not cut while the office is still
    // owed a sale or a return - those rows would have nowhere to go, and the
    // till would lose the record of what it sold.
    const act = Number(await this.get(K.activity)) || 0;
    if (await this.configured()) {
      // Only what may still be sent counts. A REFUSED or DECISION row is
      // settled - the office will never take it - so it must not trap the till
      // in a link it cannot cut.
      const waiting = (await this.db.kayanSale.count({ where: { activityId: act, status: { in: ['PENDING', 'HELD'] } } }))
        + (await this.db.kayanReturn.count({ where: { activityId: act, status: { in: ['PENDING', 'HELD'] } } }));
      if (waiting > 0) {
        throw new ConflictException(
          `المشكلة: فيه ${waiting} فاتورة أو مرتجع مش اترحّل، وفك التوصيل مش ممكن قبلهم.\n` +
          'طريقة التصحيح: رحّل الفواتير والمرتجعات من شاشة الطابور، وبعدها افك التوصيل.');
      }
    }
    for (const k of Object.values(K)) await this.db.setting.deleteMany({ where: { key: k } });
    this.access = '';
    await audit(this.db, { action: 'kayan_unpair', detail: 'فصل لايت عن سيرفر المروه' });
    return this.status();
  }

  // ───────────────────────────────────────────────────────────── status ──

  /** For every signed-in user: is it connected, how many sales wait. Nothing about the server itself. */
  async state() {
    if (!(await this.configured())) return { configured: false };
    const act = Number(await this.get(K.activity)) || 0;
    // Sales and returns wait in the same screen, so they count together: a
    // return the office refused must never hide behind a quiet sales queue.
    const [salePending, saleFailed, saleDecisions, returnPending, returnFailed, returnDecisions, countPending, countFailed] = await Promise.all([
      this.db.kayanSale.count({ where: { activityId: act, status: 'PENDING' } }),
      this.db.kayanSale.count({ where: { activityId: act, status: { in: ['HELD', 'REFUSED'] } } }),
      this.db.kayanSale.count({ where: { activityId: act, status: 'DECISION' } }),
      this.db.kayanReturn.count({ where: { activityId: act, status: 'PENDING' } }),
      this.db.kayanReturn.count({ where: { activityId: act, status: { in: ['HELD', 'REFUSED'] } } }),
      this.db.kayanReturn.count({ where: { activityId: act, status: 'DECISION' } }),
      this.db.kayanCount.count({ where: { activityId: act, status: { in: ['PENDING', 'HELD'] } } }),
      this.db.kayanCount.count({ where: { activityId: act, status: 'REFUSED' } }),
    ]);
    const lastRefresh = (await this.get(K.lastRefresh)) || '';
    const stale = lastRefresh ? (Date.now() - new Date(lastRefresh).getTime()) > 24 * 3600 * 1000 : true;
    const notices = {
      // 5.7: the read failed, the till is running on its own copy.
      refreshFailed: (await this.get(K.connected)) === '0' && (await this.get(K.lastError)) !== '',
      // 5.8: the customer copy is older than 24 hours (409 row 165). A notice, never a lock.
      customersStale: stale,
      // 5.6: the office does not recognise the device.
      deviceRevoked: (await this.get('kayanDeviceRevoked')) !== '',
      lastRefresh,
    };
    const pending = salePending + returnPending + countPending;
    const failed = saleFailed + returnFailed + countFailed;
    const decisions = saleDecisions + returnDecisions;
    return {
      configured: true,
      paired: (await this.get(K.device)) !== '',
      connected: (await this.get(K.connected)) === '1',
      notices,
      pending,
      failed,
      decisions,
      lastSync: (await this.get(K.lastSync)) || null,
      lastTryAt: (await this.get(K.lastTryAt)) || null,
      serverVersion: (await this.get(K.serverVersion)) || null,
      minClientVersion: (await this.get(K.minClientVersion)) || null,
    };
  }

  /** The settings screen (manager only). */
  async status() {
    const base = await this.state();
    if (!base.configured) return base;
    const act = Number(await this.get(K.activity)) || 0;
    const queue = await this.db.kayanSale.findMany({ where: { activityId: act, status: { not: 'SYNCED' } }, orderBy: { saleId: 'asc' }, take: 50 });
    // The returns wait in their own list, with the same answers a sale gets.
    const returns = await this.db.kayanReturn.findMany({ where: { activityId: act, status: { not: 'SYNCED' } }, orderBy: { returnId: 'asc' }, take: 50 });
    // A row is named by the receipt the customer holds and dated by when it happened, never by its database id.
    const saleRows = await this.db.sale.findMany({ where: { id: { in: queue.map((q) => q.saleId) } }, select: { id: true, number: true, at: true } });
    const saleInfo = new Map(saleRows.map((s) => [s.id, s]));
    const returnRows = await this.db.saleReturn.findMany({ where: { id: { in: returns.map((r) => r.returnId) } }, select: { id: true, number: true, at: true } });
    const returnInfo = new Map(returnRows.map((r) => [r.id, r]));
    let overwrites: string[] = [];
    try { overwrites = JSON.parse((await this.get(K.overwrites)) || '[]'); } catch { /* keep empty */ }
    return {
      ...base, server: await this.get(K.server), device: await this.get(K.device),
      lastError: (await this.get(K.lastError)) || null,
      companyCode: (await this.get(K.companyCode)) || '',
      needsCompanyCode: (await this.get(K.needCompanyCode)) === '1',
      // the office sends its warehouses only to a device whose user may see them: nothing arrives, nothing is shown
      canSeeWarehouses: (await this.companyStores()).can,
      queue: queue.map((q) => ({ ...q, number: saleInfo.get(q.saleId)?.number ?? null, at: saleInfo.get(q.saleId)?.at ?? null })),
      returns: returns.map((r) => ({ ...r, number: returnInfo.get(r.returnId)?.number ?? null, at: returnInfo.get(r.returnId)?.at ?? null })),
      // The last operations the till sent, newest first: «اتبعتت / نجحت / فشلت» and the office's own reason.
      log: await this.db.kayanOp.findMany({ where: { activityId: act }, orderBy: { id: 'desc' }, take: 50 }),
      lastFullSync: (await this.get(K.lastFullSync)) || null,
      overwrites,
    };
  }

  /** The code the manager types after the office asked for one. Saved with the connection and tried at once. */
  async setCompanyCode(code: string) {
    const c = String(code ?? '').trim().toUpperCase();
    if (!c) fail('اكتب كود الشركة.', 'الكود موجود في إعدادات الشركات في المروه.');
    if (!/^[A-Z0-9._-]{2,20}$/.test(c)) fail('كود الشركة غلط.', 'الكود حروف وأرقام زي ما هو في إعدادات الشركات في المروه.');
    await this.put(K.companyCode, c);
    await this.put(K.needCompanyCode, '');
    await this.put(K.lastError, '');
    await audit(this.db, { action: 'kayan_company_code', detail: 'كود الشركة في المروه' });
    await this.sync();
    return this.status();
  }

  // ─────────────────────────────────────────────────────────────── sync ──

  /**
   * Read the office and change nothing at the office: the catalogue, the
   * prices, the shop store's balance and the warehouses. This is what runs
   * every 30 seconds; it never starts a posting, so a read cycle can never
   * reorder the queue or turn a failure into a retry.
   */
  async refresh(): Promise<unknown> {
    if (!(await this.configured())) return this.state();
    // The same one-at-a-time rule the send and the reconcile follow: a read
    // asked for while a send is in flight waits for it instead of being
    // dropped. Dropping it meant the five-second tick could swallow the
    // thirty-second read, and a manager pressing «تحديث» saw nothing change.
    for (let i = 0; this.busy && i < 250; i++) await new Promise((r) => setTimeout(r, 20));
    if (this.busy) return this.state();
    // The claim is taken here, with nothing awaited between the check above and this line: a read and a send can
    // never both get past it, so the same row is never on the wire twice.
    this.busy = true;
    const act = Number(await this.get(K.activity)) || 0;
    const wasOffline = this.offline;
    let backOnline = false, wentOffline = false, failed = false, error = '';
    try {
      if (await this.versionProblem()) {
        await this.refreshVersions();
        if (await this.versionProblem()) return this.state();
      }
      await runInActivity(act, async () => {
        try {
          await this.pull(act);
          await this.put(K.connected, '1');
          await this.put(K.lastError, '');
          await this.put(K.lastRefresh, new Date().toISOString());
          backOnline = wasOffline;
        } catch (e: any) {
          failed = true;
          error = `${e?.message ?? e}`;
          wentOffline = !wasOffline;
          await this.put(K.connected, '0');
          await this.put(K.lastError, error.slice(0, 300));
          await this.put(K.failStreak, String((Number(await this.get(K.failStreak)) || 0) + 1));
        }
      });
    } finally { this.busy = false; }
    // The log keeps the two moments that matter to a manager: the office went away, and the office came back.
    if (failed && wentOffline) await this.logOp(act, 'conn', null, 'failed', null, `مفيش اتصال بالمروه: ${error}`);
    if (backOnline) await this.logOp(act, 'conn', null, 'ok', null, 'الاتصال بالمروه رجع، واللي كان مستني اتبعت.');
    // A till that keeps failing, or that comes back after a long absence with work waiting, reconciles the whole
    // shop by itself: nobody should have to notice that the queue has gone quiet. It goes before the send below,
    // so a send that is already running cannot make the reconcile be skipped.
    if (!failed) await this.maybeFullSync(act);
    // the office is back: everything that waited goes now, not on the queue's next turn
    if (backOnline) this.nudge();
    return this.state();
  }

  /// Sends only when the queue's own clock says it is due: 5s, 15s, 45s,
  /// 2 minutes, then every 30 minutes, eight tries in all (710 row 38).
  private async pushIfDue(force = false): Promise<void> {
    this.trace(force ? 'nudge' : 'tick');
    if (this.busy) { this.trace('busy'); return; }
    if (!(await this.configured())) { this.trace('not configured'); return; }
    const problem = await this.versionProblem();
    if (problem) { this.trace(`stopped: ${problem}`); return; }
    const act = Number(await this.get(K.activity)) || 0;
    if (!act) { this.trace('no activity'); return; }
    // A sale made since the last send is not in the queue yet: the queue is filled by the send
    // itself, so a new sale with an empty queue has to be able to start one. Without this, the
    // first sale after pairing sat on the till until someone pressed «أرسل» by hand.
    // The timer runs outside any request, and a sale belongs to an activity: asked with no activity
    // in hand, the query below is refused and the sale is never sent. The till's own activity is the
    // one in its settings, so the whole decision runs as that activity.
    const decision = await runInActivity(act, async () => {
      // a sale or a return that was just recorded, or a connection that just came back: no waiting for the clock
      if (force) return 'sending (forced)';
      const lastSaleId = await this.get(K.lastSaleId);
      const unsent = await this.hasUnsentSales(act);
      if (unsent) return `sending (unsent=true, lastSaleId=${lastSaleId || '0'}, activity=${act})`;
      const due = await this.nextPushDueAt(act);
      if (!due || due.getTime() > Date.now()) return `nothing due (lastSaleId=${lastSaleId || '0'})`;
      return `sending (unsent=false, due=${due.toISOString()}, activity=${act})`;
    });
    this.trace(decision);
    if (!decision.startsWith('sending')) return;
    await this.sync();
  }

  /// One line per send attempt, only when KAYAN_TRACE=1: the till's own account of why it did or
  /// did not send. Off by default, and it never changes what the send does.
  private trace(line: string) {
    if (process.env.KAYAN_TRACE === '1') console.log(`[kayan-tick] ${new Date().toISOString()} ${line}`);
  }

  /// Is there a sale on this till the office has not been told about yet?
  private async hasUnsentSales(act: number): Promise<boolean> {
    const from = Number(await this.get(K.lastSaleId)) || 0;
    const row = await this.db.sale.findFirst({ where: { id: { gt: from }, returnOfId: null }, select: { id: true } });
    return !!row;
  }

  private async nextPushDueAt(act: number): Promise<Date | null> {
    const [sales, returns, counts] = await Promise.all([
      this.db.kayanSale.findMany({ where: { activityId: act, status: 'PENDING' }, orderBy: { saleId: 'asc' }, take: 1, select: { tries: true, lastTryAt: true } }),
      this.db.kayanReturn.findMany({ where: { activityId: act, status: 'PENDING' }, orderBy: { returnId: 'asc' }, take: 1, select: { tries: true, lastTryAt: true } }),
      this.db.kayanCount.findMany({ where: { activityId: act, status: { in: ['PENDING', 'HELD'] } }, orderBy: { id: 'asc' }, take: 1, select: { tries: true, lastTryAt: true } }),
    ]);
    const waiting = [...sales, ...returns, ...counts].filter((row) => row.tries < PUSH_MAX_TRIES);
    if (!waiting.length) return null;
    const times = waiting.map((row) => {
      const tried = row.lastTryAt ? row.lastTryAt.getTime() : Date.now();
      const wait = row.tries < PUSH_BACKOFF_SECONDS.length ? PUSH_BACKOFF_SECONDS[row.tries] : PUSH_SLOW_SECONDS;
      return tried + wait * 1000;
    });
    return new Date(Math.min(...times));
  }

  /** Pull the catalogue and cashiers, then push the sales. Safe to call at any time: one run at a time, never throws. */
  async sync() {
    if (!(await this.configured())) return this.state();
    // One send at a time, and a send that is asked for while another is running waits for it instead of being
    // dropped: a company code just saved, a manager pressing «إرسال الآن», or a sale just recorded must reach the
    // office rather than disappear behind a send that happened to be in flight.
    for (let i = 0; this.busy && i < 250; i++) await new Promise((r) => setTimeout(r, 20));
    if (this.busy) return this.state();
    // The claim is taken here, with nothing awaited between the check above and this line. A sale nudges a send
    // and a screen can ask for another in the same moment; when both got past the check, both took the same
    // PENDING row and the office was told about one sale twice.
    this.busy = true;
    try {
      // The machine's own version decides before anything is sent: an old till
      // records data in an old shape, and a queue full of refusals is worse than
      // a till that waits for its update.
      if (await this.versionProblem()) {
        // The till cannot send, but it must still hear the office. The versions
        // that stopped it are written by the pull that never ran, so read them
        // here: an office upgrade, or a minimum the office drops, lets the till
        // work again on its own instead of waiting to be unpaired by hand.
        await this.refreshVersions();
        if (await this.versionProblem()) return this.state();
      }
      const act = Number(await this.get(K.activity)) || 0;
      await runInActivity(act, async () => {
        // the catalogue and the sales are independent: a catalogue that cannot be read must never hold back a sale
        let error = '';
        try {
          await this.pull(act);
        } catch (e: any) {
          error = `${e?.message ?? e}`;
        }
        try {
          await this.push(act);
        } catch (e: any) {
          error = error || `${e?.message ?? e}`;
        }
        // The time of the attempt itself, kept whether it worked or not: the screen's
        // «آخر محاولة» is only honest if a failure carries a time as well as a reason.
        await this.put(K.lastTryAt, new Date().toISOString());
        if (error) {
          await this.put(K.connected, '0');
          await this.put(K.lastError, error.slice(0, 300));
        } else {
          await this.put(K.connected, '1');
          await this.put(K.lastError, '');
          await this.put(K.lastSync, new Date().toISOString());
        }
      });
    } finally { this.busy = false; }
    return this.state();
  }

  /**
   * A complete reconcile: read the whole office again, then send every row that can still go, now, instead of
   * waiting for the queue's own backoff. A row the office refused waits for a person and a row it asked about
   * waits for the office, so neither is thrown at it again by this; everything else gets one clean run.
   */
  async fullSync() {
    if (!(await this.configured())) return this.state();
    // the same one-at-a-time rule as a send: the reconcile waits for the send in flight, it is never dropped
    for (let i = 0; this.busy && i < 250; i++) await new Promise((r) => setTimeout(r, 20));
    if (this.busy) return this.state();
    this.busy = true;
    const act = Number(await this.get(K.activity)) || 0;
    try {
      await runInActivity(act, async () => {
        let error = '';
        try {
          // the read is the whole catalogue, the prices and the shop store's balance, so a complete reconcile
          // starts by reading all of it again
          await this.pull(act);
        } catch (e: any) {
          error = `${e?.message ?? e}`;
        }
        // a row the office merely held (it was busy, or the sale had not arrived yet) is sent again; a refusal
        // and a question stay where a person can see them
        await this.db.kayanSale.updateMany({ where: { activityId: act, status: 'HELD' }, data: { status: 'PENDING', tries: 0, lastTryAt: null } });
        await this.db.kayanReturn.updateMany({ where: { activityId: act, status: 'HELD' }, data: { status: 'PENDING', tries: 0, lastTryAt: null } });
        try {
          await this.push(act);
        } catch (e: any) {
          error = error || `${e?.message ?? e}`;
        }
        await this.put(K.lastTryAt, new Date().toISOString());
        await this.put(K.lastFullSync, new Date().toISOString());
        await this.put(K.failStreak, '0');
        if (error) {
          await this.put(K.connected, '0');
          await this.put(K.lastError, error.slice(0, 300));
          await this.logOp(act, 'full', null, 'failed', null, `المزامنة الكاملة ما كملتش: ${error}`);
        } else {
          await this.put(K.connected, '1');
          await this.put(K.lastError, '');
          await this.put(K.lastSync, new Date().toISOString());
          await this.logOp(act, 'full', null, 'ok', null, 'مزامنة كاملة: المكتب اتقرأ من الأول، وكل اللي كان مستني اتبعت.');
        }
      });
    } finally { this.busy = false; }
    return this.state();
  }

  /// Does this till need a complete reconcile now? Five failures in a row, or half an hour away with sales still
  /// waiting, and it does one by itself, at most once every ten minutes.
  private async maybeFullSync(act: number) {
    if (!act) return;
    const streak = Number(await this.get(K.failStreak)) || 0;
    const lastSync = (await this.get(K.lastSync)) || '';
    const away = lastSync !== '' && Date.now() - new Date(lastSync).getTime() > 30 * 60 * 1000;
    const waiting = (await this.db.kayanSale.count({ where: { activityId: act, status: 'PENDING' } })) +
      (await this.db.kayanReturn.count({ where: { activityId: act, status: 'PENDING' } }));
    // The count is read once and then cleared: a till that failed five times does one complete reconcile, not one
    // on every read that follows.
    await this.put(K.failStreak, '0');
    if (!(streak >= 5 || (away && waiting > 0))) return;
    const lastFull = (await this.get(K.lastFullSync)) || '';
    if (lastFull && Date.now() - new Date(lastFull).getTime() < 10 * 60 * 1000) return;
    this.trace('full sync by itself');
    await this.fullSync();
  }

  /// The approved sentence when this till and the office disagree about the
  /// program version, or null when they agree. The till stops on it.
  async versionProblem(): Promise<string | null> {
    const server = (await this.get(K.serverVersion)).trim();
    const stated = (await this.get(K.minClientVersion)).trim();
    const minimum = stated || server;
    const mine = '0.1.0'; // kept in step with app/lib/version.dart
    const older = (a: string, b: string): number => {
      const left = a.split('.');
      const right = b.split('.');
      for (let i = 0; i < Math.max(left.length, right.length); i += 1) {
        const one = Number.parseInt(left[i] ?? '0', 10) || 0;
        const two = Number.parseInt(right[i] ?? '0', 10) || 0;
        if (one !== two) return one - two;
      }
      return 0;
    };
    if (minimum && older(mine, minimum) < 0) {
      return `عدم توافق الإصدار: إصدار البرنامج على الجهاز (${mine}) مش متوافق مع إصدار السيرفر (${server || minimum}). الترحيل متوقف لحد تحديث البرنامج.`;
    }
    if (server && older(server, mine) < 0) {
      return 'إصدار السيرفر أقدم من إصدار الجهاز. التحديث على السيرفر، وده شغل المسؤول.';
    }
    return null;
  }

  /// The one thing a stopped till is still allowed to do: ask the office which
  /// program it is. It changes nothing else and never throws.
  private async refreshVersions() {
    try {
      const boot = await this.call('GET', '/pos/bootstrap');
      await this.put(K.serverVersion, String(boot?.serverVersion ?? ''));
      await this.put(K.minClientVersion, String(boot?.minClientVersion ?? ''));
    } catch {
      // the till stays stopped, and the screen keeps saying why
    }
  }

  private async pull(act: number) {
    // Ask what changed before asking for the catalogue. Most ten-second reads
    // land on an office where nothing has, and "nothing since revision N" is
    // the whole read: the catalogue is only fetched when the office says there
    // is something new, or when a minute has passed and the parts the feed
    // does not carry (cashiers, warehouses, version) are due a look.
    const since = (await this.get(K.rev)).trim();
    let changed: any = null;
    try {
      // Without a revision the call is still worth making once: it is how the
      // till learns the office's revision, and every read after it is a delta.
      changed = await this.call('GET', since ? `/pos/changes?since=${encodeURIComponent(since)}` : '/pos/changes');
    } catch {
      // An office that does not know this route, or that answers badly, is
      // read the old way: the full catalogue is always a correct answer.
      changed = null;
    }
    if (since && changed && changed.full !== true && changed.unchanged === true) {
      const fullAt = Number(await this.get(K.fullAt)) || 0;
      if (Date.now() - fullAt < FULL_EVERY_MS) return;
    }
    const boot = await this.call('GET', '/pos/bootstrap');
    await this.put(K.fullAt, String(Date.now()));
    const rev = String(changed?.rev ?? '').trim();
    if (rev) await this.put(K.rev, rev);
    // The office says which program it is and the oldest till it accepts: a
    // till that is older stops selling and syncing instead of sending data the
    // office would record in an old shape.
    // Written on every pull, never only when present: an office that stops
    // naming a minimum has lifted it, and a value left behind would keep the
    // till stopped for ever.
    await this.put(K.serverVersion, String(boot?.serverVersion ?? ''));
    await this.put(K.minClientVersion, String(boot?.minClientVersion ?? ''));
    if (boot?.company?.id) await this.put(K.company, String(boot.company.id));
    // Every warehouse in the office, with the shop store marked: the till shows
    // them all and sells from the shop store only (scenario 4.3).
    if (Array.isArray(boot?.warehouses)) await this.put(K.warehouses, JSON.stringify(boot.warehouses));
    // The other stores of the company, with what each holds, only when the office allowed this user to look.
    // Written on every pull: an office that stops allowing it has withdrawn it, and a copy left behind would keep
    // showing stores the user may no longer see.
    await this.put(K.companyStores, JSON.stringify(companyStoresOf(boot)));
    const notes: string[] = [];
    // The company's catalogue is copied, never merged: the till's own items,
    // prices and stock stay exactly as they are. The copy is what a cashier
    // with the permission may look at, and what a sale is matched against by
    // barcode when the office has the same item.
    const stock = new Map<string, number>((boot.stock ?? []).map((s: any) => [String(s.itemId), Math.round(Number(s.quantity))]));
    for (const k of boot.items ?? []) {
      const data = {
        code: k.code ? String(k.code) : null,
        barcode: k.barcode ? String(k.barcode) : null,
        nameAr: k.nameAr ? String(k.nameAr) : null,
        nameEn: k.nameEn ? String(k.nameEn) : null,
        unit: k.unit ? String(k.unit) : null,
        pricePiasters: toPiasters(k.salePrice),
        stock: stock.get(String(k.id)) ?? 0,
        active: k.isActive !== false,
      };
      await this.db.companyItem.upsert({
        where: { activityId_kayanId: { activityId: act, kayanId: String(k.id) } },
        create: { activityId: act, kayanId: String(k.id), ...data },
        update: data,
      });
    }
    // An item the office deleted is marked inactive in the copy, not closed on
    // the till: the till sells its own catalogue.
    const present = new Set<string>((boot.items ?? []).map((k: any) => String(k.id)));
    const stale = await this.db.companyItem.findMany({ where: { activityId: act, active: true } });
    const gone = stale.filter((row) => !present.has(row.kayanId));
    if (gone.length) {
      await this.db.companyItem.updateMany({ where: { activityId: act, kayanId: { in: gone.map((g) => g.kayanId) } }, data: { active: false } });
    }
    for (const c of boot.customers ?? []) {
      const data = {
        code: c.code ? String(c.code) : null,
        nameAr: c.nameAr ? String(c.nameAr) : null,
        nameEn: c.nameEn ? String(c.nameEn) : null,
        phone: c.phone ? String(c.phone) : null,
        active: c.isActive !== false,
      };
      await this.db.companyCustomer.upsert({
        where: { activityId_kayanId: { activityId: act, kayanId: String(c.id) } },
        create: { activityId: act, kayanId: String(c.id), ...data },
        update: data,
      });
    }
    // Paired, the office's catalogue is the catalogue the till sells from:
    // pulled items are real items, not a display copy (owner decision 1068-1).
    if (await this.paired()) notes.push(...await this.mirrorCatalogue(act, boot));
    for (const c of boot.cashiers ?? []) await this.takeCashier(c, notes);
    if (notes.length) {
      let old: string[] = [];
      try { old = JSON.parse((await this.get(K.overwrites)) || '[]'); } catch { /* start again */ }
      await this.put(K.overwrites, JSON.stringify([...notes, ...old].slice(0, 50)));
      for (const n of notes) await audit(this.db, { action: 'kayan_overwrite', detail: n });
    }
  }

  /**
   * The office's items become the till's items: same names, same prices, and
   * the shop store's balance. Matching is by the mapping we already keep, then
   * the barcode, then the code - so an item the shop made before pairing is
   * reused instead of duplicated, and nothing local is ever deleted.
   *
   * The balance written is the office's balance minus what the till has sold
   * but not yet posted, so a queued sale is not shown as stock twice.
   */
  private async mirrorCatalogue(act: number, boot: any): Promise<string[]> {
    const notes: string[] = [];
    const stock = new Map<string, number>((boot.stock ?? []).map((s: any) => [String(s.itemId), Number(s.quantity)]));
    const waiting = await this.pendingQuantities(act);
    // A count the office has not taken yet still counts at the till: without
    // this, the next read would undo what the cashier just counted.
    const counted = await this.pendingCountDeltas(act);
    const known = new Map<string, number>();   // kayanId -> local item id
    for (const row of await this.db.kayanItem.findMany({ where: { activityId: act } })) known.set(row.kayanId, row.itemId);

    for (const k of boot.items ?? []) {
      const kayanId = String(k.id);
      const barcode = k.barcode ? String(k.barcode) : null;
      const code = k.code ? String(k.code) : null;
      const name = String(k.nameAr ?? k.nameEn ?? '').trim() || 'صنف';
      const price = toPiasters(k.salePrice);
      const active = k.isActive !== false;
      const balance = Math.max(0, Math.round(stock.get(kayanId) ?? 0) - (waiting.get(kayanId) ?? 0) + (counted.get(kayanId) ?? 0));

      let itemId = known.get(kayanId) ?? null;
      if (itemId) {
        const gone = await this.db.item.findFirst({ where: { activityId: act, id: itemId }, select: { id: true } });
        if (!gone) itemId = null;
      }
      if (!itemId && barcode) {
        const same = await this.db.item.findFirst({ where: { activityId: act, barcode }, select: { id: true } });
        if (same) itemId = same.id;
      }
      if (!itemId && code) {
        const same = await this.db.item.findFirst({ where: { activityId: act, code }, select: { id: true } });
        if (same) itemId = same.id;
      }

      if (!itemId) {
        const made = await this.db.item.create({
          data: {
            activityId: act, name, code, barcode, pricePiasters: price, costPiasters: 0,
            unit: k.unit ? String(k.unit) : 'قطعة', stock: balance, active,
          },
          select: { id: true },
        });
        itemId = made.id;
      } else {
        // The office's name, price and status win; the shop's own fields (cost,
        // shelf, min stock, units) are left exactly as the shop set them.
        await this.db.item.update({
          where: { id: itemId },
          data: { name, pricePiasters: price, active, stock: balance, ...(code ? { code } : {}), ...(barcode ? { barcode } : {}) },
        });
      }
      await this.db.kayanItem.upsert({
        where: { activityId_kayanId: { activityId: act, kayanId } },
        create: { activityId: act, kayanId, itemId },
        update: { itemId },
      });
    }
    return notes;
  }

  /// What the till has sold but not yet posted, in base units, per office item.
  private async pendingQuantities(act: number): Promise<Map<string, number>> {
    const out = new Map<string, number>();
    const rows = await this.db.kayanSale.findMany({ where: { activityId: act, status: { in: ['PENDING', 'HELD'] } }, select: { saleId: true } });
    if (!rows.length) return out;
    const lines = await this.db.saleLine.findMany({
      where: { saleId: { in: rows.map((r) => r.saleId) } },
      select: { itemId: true, qty: true, unitFactor: true },
    });
    const map = await this.db.kayanItem.findMany({ where: { activityId: act } });
    const byItem = new Map<number, string>();
    for (const m of map) byItem.set(m.itemId, m.kayanId);
    for (const line of lines) {
      const kayanId = byItem.get(line.itemId);
      if (!kayanId) continue;
      out.set(kayanId, (out.get(kayanId) ?? 0) + line.qty * (line.unitFactor || 1));
    }
    return out;
  }

  /**
   * The transfers waiting for this till's warehouse, and what became of them.
   *
   * Read only, by the owner's decision (1068 v5, 3.2 and 3.4): the approval is
   * made in the office by a manager account, and the till shows the state. When
   * the office cannot be reached the last answer is shown, marked stale, so the
   * shop can still see what is on its way.
   */
  async notices(): Promise<any> {
    try {
      const live = await this.call('GET', '/pos/notices');
      await this.put(K.notices, JSON.stringify(live ?? {}));
      return { ...(live ?? {}), stale: false };
    } catch (e: any) {
      let cached: any = null;
      try { cached = JSON.parse((await this.get(K.notices)) || 'null'); } catch { cached = null; }
      if (!cached || !Array.isArray(cached.notices)) throw e;
      return { ...cached, stale: true };
    }
  }

  /**
   * A transfer between two of the office's warehouses, asked for at the till.
   * The office decides the stages and the receipt; the till only asks. Every
   * line names the office's own item, because the till's catalogue is the
   * office's catalogue while paired.
   */
  async transfer(input: { fromWarehouseId?: string; toWarehouseId?: string; note?: string; documentDate?: string; clientKey?: string; lines?: Array<{ kayanId?: string; quantity?: string | number }> }) {
    if (!(await this.paired())) {
      throw new ConflictException(
        'المشكلة: التحويل بين مخازن المروه محتاج الجهاز يكون مقترن بالمروه.\n' +
        'طريقة التصحيح: اقترن الجهاز من شاشة الاتصال، وبعدها جرّب التحويل تاني.');
    }
    const from = String(input?.fromWarehouseId ?? '').trim();
    const to = String(input?.toWarehouseId ?? '').trim();
    if (!from || !to) fail('اختار مخزن الصرف ومخزن الاستلام.', 'اختار المخزنين من القايمة وجرّب تاني.');
    if (from === to) fail('مخزن الصرف ومخزن الاستلام نفس المخزن.', 'اختار مخزن استلام مختلف.');
    const lines = (input?.lines ?? []).filter((l) => l && String(l.kayanId ?? '').trim() && Number(l.quantity) > 0);
    if (!lines.length) fail('التحويل فاضي.', 'حدّد صنف وكمية أكبر من صفر.');
    const body = {
      fromWarehouseId: from,
      toWarehouseId: to,
      documentDate: input?.documentDate ? String(input.documentDate).slice(0, 10) : undefined,
      note: input?.note ? String(input.note).slice(0, 200) : undefined,
      idempotencyKey: String(input?.clientKey ?? '').trim() || randomBytes(12).toString('hex'),
      lines: lines.map((l) => ({ itemId: String(l.kayanId).trim(), quantity: String(l.quantity) })),
    };
    try {
      return await this.call('POST', '/pos/transfers', body);
    } catch (e: any) {
      // The office's own words are the ones the shop reads: they name the
      // problem and the fix (1068 v5, 4.5 and 4.7 included).
      const message = `${e?.message ?? e}`;
      throw new ConflictException(message.includes('المشكلة:') ? message
        : `المشكلة: التحويل ما اتسجلش في المروه. ${message.slice(0, 160)}\n` +
          'طريقة التصحيح: راجع الاتصال ورصيد مخزن الصرف، وبعدها جرّب تاني.');
    }
  }

  /**
   * A stock count made at the till goes to the office as a count document
   * (1068 v5, 2.4). Only items the office knows are sent; an item the office
   * has never seen is counted locally and nothing is claimed about it there.
   *
   * `delta` is what the count changed locally. While the row is still waiting
   * it is added to the office's balance in the mirror, so the count the cashier
   * just made is not undone by the next read; once the office has taken the
   * document the till shows the office's own figure again.
   */
  async enqueueCount(lines: Array<{ itemId: number; counted: number; before: number }>, note?: string): Promise<{ queued: number }> {
    if (!(await this.paired()) || !lines.length) return { queued: 0 };
    const act = Number(await this.get(K.activity)) || 0;
    const maps = await this.db.kayanItem.findMany({ where: { activityId: act } });
    const kayanOf = new Map(maps.map((m) => [m.itemId, m.kayanId]));
    const rows = lines
      .filter((line) => kayanOf.has(line.itemId))
      .map((line) => ({ kayanId: kayanOf.get(line.itemId)!, counted: line.counted, delta: line.counted - line.before }));
    if (!rows.length) return { queued: 0 };
    await this.db.kayanCount.create({
      data: {
        activityId: act,
        clientKey: `COUNT-${randomBytes(8).toString('hex')}`,
        lines: JSON.stringify(rows),
        note: note ? String(note).slice(0, 200) : null,
      },
    });
    return { queued: 1 };
  }

  /** Sends the counts the office has not taken yet. Each is its own document. */
  private async pushCounts(act: number): Promise<void> {
    const waiting = await this.db.kayanCount.findMany({ where: { activityId: act, status: { in: ['PENDING', 'HELD'] } }, orderBy: { id: 'asc' }, take: 20 });
    for (const row of waiting) {
      let lines: Array<{ kayanId: string; counted: number }> = [];
      try { lines = JSON.parse(row.lines); } catch { lines = []; }
      if (!lines.length) {
        await this.db.kayanCount.update({ where: { id: row.id }, data: { status: 'REFUSED', message: 'الجرد مالوش أصناف معروفة في المروه.' } });
        continue;
      }
      try {
        const answer = await this.call('POST', '/pos/counts', {
          idempotencyKey: row.clientKey,
          documentDate: row.createdAt.toISOString().slice(0, 10),
          ...(row.note ? { note: row.note } : {}),
          lines: lines.map((line) => ({ itemId: line.kayanId, countedQuantity: String(line.counted) })),
        });
        await this.db.kayanCount.update({
          where: { id: row.id },
          data: { status: 'SYNCED', documentNumber: answer?.documentNumber ? String(answer.documentNumber) : null, reason: null, message: null, tries: { increment: 1 }, lastTryAt: new Date() },
        });
      } catch (e: any) {
        // The office's own sentence is what the shop reads (two lines: the
        // problem, then the fix). A refusal is final; anything else retries.
        const message = `${e?.message ?? e}`.slice(0, 300);
        const final = typeof e?.status === 'number' && e.status >= 400 && e.status < 500;
        await this.db.kayanCount.update({
          where: { id: row.id },
          data: { status: final ? 'REFUSED' : 'HELD', message, reason: e?.code ? String(e.code) : null, tries: { increment: 1 }, lastTryAt: new Date() },
        });
      }
    }
  }

  /** What the counts still waiting change, per office item, for the mirror. */
  private async pendingCountDeltas(act: number): Promise<Map<string, number>> {
    const out = new Map<string, number>();
    const rows = await this.db.kayanCount.findMany({ where: { activityId: act, status: { in: ['PENDING', 'HELD'] } } });
    for (const row of rows) {
      let lines: Array<{ kayanId: string; delta: number }> = [];
      try { lines = JSON.parse(row.lines); } catch { continue; }
      for (const line of lines) out.set(line.kayanId, (out.get(line.kayanId) ?? 0) + (Number(line.delta) || 0));
    }
    return out;
  }

  /**
   * The company's other stores and their balances, as the last read saw them. Read only: nothing here is sold from.
   * `can` is the office's answer for this till's user, not a guess from the list being non-empty.
   */
  async companyStores(): Promise<{ can: boolean; stores: any[] }> {
    try {
      const j = JSON.parse((await this.get(K.companyStores)) || '{}');
      return { can: j.can === true, stores: Array.isArray(j.stores) ? j.stores : [] };
    } catch { return { can: false, stores: [] }; }
  }

  /** This till's own store, named as the office names it. */
  async ownStore(): Promise<{ id: string; code: string; name: string } | null> {
    const own = (await this.warehouses()).find((w: any) => w?.isShop) ?? null;
    return own ? { id: String(own.id), code: String(own.code ?? ''), name: String(own.nameAr || own.code || own.id) } : null;
  }

  /** The office's warehouses, as the last read saw them. Read only. */
  async warehouses(): Promise<any[]> {
    try { return JSON.parse((await this.get(K.warehouses)) || '[]'); } catch { return []; }
  }

  /** A KAYAN cashier becomes a Lite cashier. KAYAN's badge is accepted at the till; if Lite had a different one, KAYAN's wins and the screen says so. */
  private async takeCashier(c: any, notes: string[]) {
    const kid = String(c.userId);
    let u = await this.db.user.findFirst({ where: { kayanUserId: kid } });
    if (!u) {
      const same = await this.db.user.findUnique({ where: { username: String(c.username) } });
      if (same) {
        if (same.role !== 'CASHIER' || same.kayanUserId) return; // never take over an owner, manager or another KAYAN link
        u = await this.db.user.update({ where: { id: same.id }, data: { kayanUserId: kid } });
      } else {
        u = await this.db.user.create({
          data: { username: String(c.username), passwordHash: await bcrypt.hash(randomBytes(24).toString('hex'), 10), fullName: String(c.nameAr || c.nameEn || c.username), role: 'CASHIER', job: 'CASHIER', mustChangePassword: false, kayanUserId: kid },
        });
      }
    }
    const data: Record<string, unknown> = {};
    if (u.kayanBadgeHash !== (c.badgeHash ?? null)) data.kayanBadgeHash = c.badgeHash ?? null;
    if (c.badgeHash && u.badgeHash) {
      data.badgeHash = null; data.badgeSetAt = null;
      notes.push(`كارت «${u.fullName}» اتغيّر لكارت المروه لأن المروه هو الأساس. كارت لايت القديم اتلغى.`);
    }
    if (Object.keys(data).length) await this.db.user.update({ where: { id: u.id }, data });
  }

  /**
   * What a re-send would do, for the manager to see before anything moves: the office was restored from an older
   * backup, so the sales KAYAN lost are the ones made in this window. Nothing is sent by asking this.
   */
  // ────────────────────────────────────────────── the read-only copy ──

  /**
   * The office's catalogue as it stood at the last sync. Read only: the till
   * sells Lite's own items, and this is what a cashier with the permission may
   * look at. `q` matches the Arabic or English name, the code or the barcode.
   */
  async mirrorItems(q = '') {
    const act = Number(await this.get(K.activity)) || 0;
    const term = q.trim();
    const rows = await this.db.companyItem.findMany({
      where: {
        activityId: act,
        active: true,
        ...(term
          ? {
              OR: [
                { nameAr: { contains: term, mode: 'insensitive' as const } },
                { nameEn: { contains: term, mode: 'insensitive' as const } },
                { code: { contains: term, mode: 'insensitive' as const } },
                { barcode: { contains: term, mode: 'insensitive' as const } },
              ],
            }
          : {}),
      },
      orderBy: [{ nameAr: 'asc' }, { nameEn: 'asc' }],
      take: 200,
    });
    return rows.map((r) => ({
      kayanId: r.kayanId,
      code: r.code,
      barcode: r.barcode,
      nameAr: r.nameAr,
      nameEn: r.nameEn,
      unit: r.unit,
      pricePiasters: r.pricePiasters,
      stock: r.stock,
    }));
  }

  /** The office's customers as they stood at the last sync. Read only. */
  async mirrorCustomers(q = '') {
    const act = Number(await this.get(K.activity)) || 0;
    const term = q.trim();
    const rows = await this.db.companyCustomer.findMany({
      where: {
        activityId: act,
        active: true,
        ...(term
          ? {
              OR: [
                { nameAr: { contains: term, mode: 'insensitive' as const } },
                { nameEn: { contains: term, mode: 'insensitive' as const } },
                { code: { contains: term, mode: 'insensitive' as const } },
                { phone: { contains: term, mode: 'insensitive' as const } },
              ],
            }
          : {}),
      },
      orderBy: [{ nameAr: 'asc' }, { nameEn: 'asc' }],
      take: 200,
    });
    return rows.map((r) => ({
      kayanId: r.kayanId,
      code: r.code,
      nameAr: r.nameAr,
      nameEn: r.nameEn,
      phone: r.phone,
    }));
  }

  async resendPreview(days = 30) {
    if (!(await this.configured())) return { configured: false, count: 0, totalPiasters: 0, from: null, to: null };
    const span = this.span(days);
    const sales = await this.db.sale.findMany({
      where: { at: { gte: span.from }, status: 'POSTED', returnOfId: null },
      select: { totalPiasters: true },
    });
    return {
      configured: true,
      count: sales.length,
      totalPiasters: sales.reduce((a, s) => a + s.totalPiasters, 0),
      from: span.from.toISOString(),
      to: new Date().toISOString(),
    };
  }

  /**
   * The manager's answer to a restore: every sale the till made in the window goes back into the queue and is sent with
   * the key it already had. KAYAN keeps the ones it still has (same key, same content = the same invoice) and books the
   * ones the restore lost. Nothing is duplicated, and a sale KAYAN holds with different content comes back as a refusal
   * the manager sees, never as a silent second invoice.
   */
  async resend(days = 30) {
    if (!(await this.configured())) return this.status();
    const act = Number(await this.get(K.activity)) || 0;
    const device = await this.get(K.device);
    const span = this.span(days);
    const sales = await this.db.sale.findMany({
      where: { at: { gte: span.from }, status: 'POSTED', returnOfId: null },
      orderBy: { id: 'asc' },
      select: { id: true, number: true },
    });
    for (const s of sales) {
      await this.db.kayanSale.upsert({
        where: { saleId: s.id },
        update: { status: 'PENDING', reason: null, message: null },
        create: { saleId: s.id, activityId: act, clientKey: `${device}-L${act}-${s.number}` },
      });
    }
    await audit(this.db, { action: 'kayan_resend', detail: `إعادة إرسال ${sales.length} فاتورة من الجهاز بعد استرجاع نسخة على المروه` });
    await this.sync();
    return this.status();
  }

  private span(days: number) {
    const d = Math.max(1, Math.min(365, Number(days) || 30));
    return { from: new Date(Date.now() - d * 86_400_000) };
  }

  /**
   * A manager re-sends one sale, not the whole queue.
   *
   * KAYAN holds a sale when a person has to decide something - a price, a
   * stock figure. Once that is settled at the office, sending that one row
   * again is enough: the rest of the queue keeps waiting as it was, and the row
   * remembers how many times it was tried. A sale that needs a decision (an
   * item the office removed) is not retried here; that answer comes from the
   * office, not from pressing the button again.
   */
  async retrySale(saleId: number) {
    const act = Number(await this.get(K.activity)) || 0;
    const row = await this.db.kayanSale.findFirst({ where: { activityId: act, saleId } });
    if (!row) fail('البيعة دي مش موجودة في قائمة الإرسال.', 'حدّث الشاشة وحاول تاني.');
    if (row!.status === 'SYNCED') return { saleId, status: 'SYNCED', requeued: false };
    if (row!.status === 'DECISION') {
      fail('البيعة دي مستنية قرار من المكتب (صنف اتشال من المروه).', 'مش بتتبعت تاني من الكاشير؛ القرار من المكتب.');
    }
    await this.db.kayanSale.update({ where: { saleId }, data: { status: 'PENDING', reason: null, message: null } });
    await audit(this.db, { action: 'kayan_retry', detail: `إعادة إرسال بيعة واحدة (${saleId})` });
    return { saleId, status: 'PENDING', requeued: true };
  }

  private async push(act: number) {
    // Counts first: they are few, and a count the office is waiting for blocks
    // nothing, but sending it early keeps the till's figures honest.
    await this.pushCounts(act);
    const device = await this.get(K.device);
    // 1. every sale made since pairing becomes a row to send
    const from = Number(await this.get(K.lastSaleId)) || 0;
    const fresh = await this.db.sale.findMany({ where: { id: { gt: from }, returnOfId: null }, orderBy: { id: 'asc' }, take: 500, select: { id: true, number: true } });
    // A row that cannot be written must not be walked past: lastSaleId only moves over sales that
    // are really in the queue, and the failure is kept where the screen shows it.
    let queued = from;
    for (const s of fresh) {
      try {
        await this.db.kayanSale.create({ data: { saleId: s.id, activityId: act, clientKey: `${device}-L${act}-${s.number}` } });
        queued = s.id;
      } catch (e: any) {
        if (e?.code === 'P2002') { queued = s.id; continue; } // already in the queue
        const message = `مش قادر أسجل البيعة رقم ${s.number} في طابور الإرسال: ${e?.message ?? e}`;
        await this.put(K.lastError, message.slice(0, 300));
        this.trace(`queue write failed: ${message}`);
        break;
      }
    }
    if (queued !== from) await this.put(K.lastSaleId, String(queued));
    this.trace(`push: fresh=${fresh.length} lastSaleId=${fresh.length ? fresh[fresh.length - 1].id : from}`);

    // 2. send what waits
    const waiting = await this.db.kayanSale.findMany({ where: { activityId: act, status: 'PENDING' }, orderBy: { saleId: 'asc' }, take: BATCH });
    this.trace(`push: waiting=${waiting.length}`);
    if (!waiting.length) {
      await this.pushReturns(act, device);
      return;
    }
    const maps = await this.db.kayanItem.findMany({ where: { activityId: act } });
    const kayanOf = new Map(maps.map(m => [m.itemId, m.kayanId]));
    // A till item is not the office's item: the two catalogues are separate.
    // They meet on the barcode, which both sides already carry, so a sale of
    // an item the office also has needs no hand-made mapping.
    const mirror = await this.db.companyItem.findMany({ where: { activityId: act } });
    const kayanByBarcode = new Map(mirror.filter(m => m.barcode).map(m => [String(m.barcode), m.kayanId]));
    const kayanByCode = new Map(mirror.filter(m => m.code).map(m => [String(m.code), m.kayanId]));
    const bodies: Array<{ row: (typeof waiting)[number]; body: Record<string, unknown>; number: number }> = [];
    for (const row of waiting) {
      const sale = await this.db.sale.findUnique({ where: { id: row.saleId }, include: { lines: true, party: true, user: true } });
      if (!sale) { await this.db.kayanSale.update({ where: { saleId: row.saleId }, data: { status: 'REFUSED', reason: 'LITE_SALE_MISSING', message: 'البيعة مش موجودة في لايت.' } }); await this.logOp(act, 'sale', row.saleId, 'failed', 'LITE_SALE_MISSING', 'البيعة مش موجودة على الجهاز.'); continue; }
      if (sale.status !== 'POSTED') { await this.db.kayanSale.update({ where: { saleId: row.saleId }, data: { status: 'REFUSED', reason: 'LITE_SALE_NOT_POSTED', message: 'البيعة اتلغت قبل ما تتبعت.' } }); await this.logOp(act, 'sale', sale.number, 'failed', 'LITE_SALE_NOT_POSTED', 'البيعة اتلغت قبل ما تتبعت.'); continue; }
      const itemIds = [...new Set(sale.lines.map(l => l.itemId))];
      const ownItems = await this.db.item.findMany({ where: { id: { in: itemIds } }, select: { id: true, barcode: true, code: true } });
      // Barcode first, then the item's code: either one identifies the same
      // goods at the office. Neither means the sale waits for a person.
      const kayanFor = this.itemResolver(ownItems, kayanOf, kayanByBarcode, kayanByCode);
      const m = toKayanSale({ ...sale, activityId: act, kayanCashierId: sale.user.kayanUserId }, device, kayanFor);
      if (!m.body) {
        await this.db.kayanSale.update({ where: { saleId: row.saleId }, data: { status: 'DECISION', message: 'الصنف ده اتشال من المروه. الفاتورة محفوظة ومستنية قرار من المكتب: الصنف يرجع ولا الفاتورة تتلغي؟', reason: 'KAYAN_ITEM_MISSING', tries: { increment: 1 }, lastTryAt: new Date() } });
        await this.logOp(act, 'sale', sale.number, 'failed', 'KAYAN_ITEM_MISSING', 'الصنف ده مش موجود في المروه. الفاتورة مستنية قرار من المكتب.');
        continue;
      }
      bodies.push({ row, body: m.body, number: sale.number });
    }
    if (!bodies.length) return;
    const answer = await this.call('POST', '/pos/sales', { batchKey: `${device}-B${Date.now()}-${randomBytes(3).toString('hex')}`, sales: bodies.map(b => b.body) });
    const results = new Map<string, AnswerRow>((answer?.sales ?? []).map((r: AnswerRow) => [r.clientKey, r]));
    // The balance the office answers with, kept for the shelf write below.
    const shelf: Array<{ itemId: string; quantity: string }> = [];
    for (const { row, number } of bodies) {
      const r = results.get(row.clientKey);
      const base = { tries: { increment: 1 }, lastTryAt: new Date() };
      if (!r) { await this.db.kayanSale.update({ where: { saleId: row.saleId }, data: base }); await this.logOp(act, 'sale', number, 'sent', null, 'الفاتورة اتبعتت للمروه، ولسه مفيش رد عليها.'); continue; }
      const status = r.status === 'SETTLING' ? 'PENDING' : String(r.status);
      await this.db.kayanSale.update({ where: { saleId: row.saleId }, data: { ...base, status, invoiceNumber: r.invoiceNumber ?? null, reason: r.reason ?? null, message: r.message ?? null } });
      // «نجحت» is the office taking the invoice. Everything else keeps its own word, and the office's reason with it.
      await this.logOp(act, 'sale', number, status === 'SYNCED' ? 'ok' : status === 'PENDING' ? 'sent' : 'failed', r.reason ?? null, r.message ?? null);
      if (status === 'SYNCED' && Array.isArray(r.stock)) shelf.push(...r.stock);
    }
    if (shelf.length) await this.applyShelf(act, shelf);
    // A return waits for its sale: sending it in the same run, after the
    // sales, is what lets a return rung offline in the same shift land.
    await this.pushReturns(act, device);
  }

  /**
   * The shelf balance the office answered a sale with, written onto the till's
   * own items.
   *
   * KAYAN books the sale and answers with the balance of the till's warehouse
   * for every item the sale touched. Without this the till kept showing what it
   * believed it had until its next catalogue read, so a cashier who sold the
   * last carton still saw it on the shelf and promised it to the next customer.
   * The office owns stock, so its number is the one written here. Nothing is
   * written when the office says nothing, and a till that cannot reach the
   * office keeps selling on its own count.
   */
  private async applyShelf(act: number, stock: Array<{ itemId: string; quantity: string }>) {
    const mine = await this.db.item.findMany({ where: { activityId: act }, select: { id: true, barcode: true, code: true } });
    const byBarcode = new Map(mine.filter(i => i.barcode).map(i => [String(i.barcode), i.id]));
    const byCode = new Map(mine.filter(i => i.code).map(i => [String(i.code), i.id]));
    // The office's item an item of ours was sold as: the pairing keeps that
    // pair, and a sale matched by barcode or code only has the mirror row.
    const liteOf = new Map<number, string>();
    for (const m of await this.db.kayanItem.findMany({ where: { activityId: act } })) liteOf.set(m.itemId, m.kayanId);
    const kayanToLite = new Map<string, number>();
    for (const [itemId, kayanId] of liteOf) kayanToLite.set(kayanId, itemId);
    const mirror = await this.db.companyItem.findMany({ where: { activityId: act } });
    for (const m of mirror) {
      if (kayanToLite.has(m.kayanId)) continue;
      const byBar = m.barcode ? byBarcode.get(String(m.barcode)) : undefined;
      const byOwnCode = m.code ? byCode.get(String(m.code)) : undefined;
      const hit = byBar ?? byOwnCode;
      if (hit !== undefined) kayanToLite.set(m.kayanId, hit);
    }
    let written = 0;
    for (const row of stock) {
      const itemId = kayanToLite.get(row.itemId);
      if (itemId === undefined) continue;
      const qty = Math.round(Number(row.quantity));
      if (!Number.isFinite(qty)) continue;
      const before = mine.find(i => i.id === itemId);
      await this.db.item.update({ where: { id: itemId }, data: { stock: qty } });
      if (before) written += 1;
    }
    if (written) this.trace(`shelf: ${written} balance(s) taken from the office's answer`);
  }

  /**
   * Sends the returns the till rung, oldest first, with the same key rules a
   * sale uses. A return whose sale has not reached the office waits: KAYAN
   * answers PENDING and the next run tries it again.
   */
  private async pushReturns(act: number, device: string) {
    // Every return the till rung goes to the office: a return with no queue row is queued here, so a return
    // recorded while the till was unpaired, or before this ran, is never left behind on the machine.
    const rung = await this.db.saleReturn.findMany({ where: { activityId: act }, orderBy: { id: 'asc' }, take: 500, select: { id: true, number: true } });
    const queued = new Set((await this.db.kayanReturn.findMany({ where: { activityId: act }, select: { returnId: true } })).map((r) => r.returnId));
    for (const r of rung) {
      if (queued.has(r.id)) continue;
      try {
        await this.db.kayanReturn.create({ data: { returnId: r.id, activityId: act, clientKey: returnKey(device, act, r.number) } });
      } catch {
        // A row that is already there is not a failure. Anything else stops the walk here, so the
        // return is tried again next run instead of being skipped for ever.
        const there = await this.db.kayanReturn.findUnique({ where: { returnId: r.id } }).catch(() => null);
        if (!there) break;
      }
    }
    await this.put(K.lastReturnId, String(rung.length ? rung[rung.length - 1].id : 0));

    const waiting = await this.db.kayanReturn.findMany({ where: { activityId: act, status: 'PENDING' }, orderBy: { returnId: 'asc' }, take: BATCH });
    if (!waiting.length) return;

    const maps = await this.db.kayanItem.findMany({ where: { activityId: act } });
    const kayanOf = new Map(maps.map(m => [m.itemId, m.kayanId]));
    const mirror = await this.db.companyItem.findMany({ where: { activityId: act } });
    const kayanByBarcode = new Map(mirror.filter(m => m.barcode).map(m => [String(m.barcode), m.kayanId]));
    const kayanByCode = new Map(mirror.filter(m => m.code).map(m => [String(m.code), m.kayanId]));
    const bodies: Array<{ row: (typeof waiting)[number]; body: Record<string, unknown>; number: number }> = [];
    for (const row of waiting) {
      const ret = await this.db.saleReturn.findUnique({
        where: { id: row.returnId },
        include: { lines: { include: { saleLine: { select: { unitFactor: true } } } }, sale: { select: { id: true, number: true } } },
      });
      if (!ret) { await this.db.kayanReturn.update({ where: { returnId: row.returnId }, data: { status: 'REFUSED', reason: 'LITE_RETURN_MISSING', message: 'المرتجع مش موجود على الجهاز.', tries: { increment: 1 }, lastTryAt: new Date() } }); await this.logOp(act, 'return', row.returnId, 'failed', 'LITE_RETURN_MISSING', 'المرتجع مش موجود على الجهاز.'); continue; }
      const original = ret.sale;
      if (!original) { await this.db.kayanReturn.update({ where: { returnId: row.returnId }, data: { status: 'REFUSED', reason: 'LITE_SALE_MISSING', message: 'الفاتورة اللي المرتجع بيرجعها مش موجودة على الجهاز.', tries: { increment: 1 }, lastTryAt: new Date() } }); await this.logOp(act, 'return', ret.number, 'failed', 'LITE_SALE_MISSING', 'الفاتورة اللي المرتجع بيرجعها مش موجودة على الجهاز.'); continue; }
      const itemIds = [...new Set(ret.lines.map(l => l.itemId))];
      const ownItems = await this.db.item.findMany({ where: { id: { in: itemIds } }, select: { id: true, barcode: true, code: true } });
      const kayanFor = this.itemResolver(ownItems, kayanOf, kayanByBarcode, kayanByCode);
      const m = toKayanReturn({
        number: ret.number,
        activityId: act,
        returnedAt: ret.at,
        at: ret.at,
        originalNumber: original.number,
        refundCashPiasters: ret.refundCashPiasters,
        refundCardPiasters: ret.refundCardPiasters,
        lines: ret.lines.map((l) => ({ itemId: l.itemId, qty: l.qty, unitFactor: l.saleLine?.unitFactor ?? 1 })),
      }, device, kayanFor);
      if (!m.body) {
        await this.db.kayanReturn.update({ where: { returnId: row.returnId }, data: { status: 'DECISION', message: 'الصنف ده اتشال من المروه. المرتجع محفوظ ومستني قرار من المكتب: الصنف يرجع ولا المرتجع يتلغي؟', reason: 'KAYAN_ITEM_MISSING', tries: { increment: 1 }, lastTryAt: new Date() } });
        await this.logOp(act, 'return', ret.number, 'failed', 'KAYAN_ITEM_MISSING', 'الصنف ده مش موجود في المروه. المرتجع مستني قرار من المكتب.');
        continue;
      }
      bodies.push({ row, body: m.body, number: ret.number });
    }
    if (!bodies.length) return;

    const answer = await this.call('POST', '/pos/returns', { batchKey: `${device}-RB${Date.now()}-${randomBytes(3).toString('hex')}`, returns: bodies.map(b => b.body) });
    const results = new Map<string, AnswerRow>((answer?.returns ?? []).map((r: AnswerRow) => [r.clientKey, r]));
    for (const { row, number } of bodies) {
      const r = results.get(row.clientKey);
      const base = { tries: { increment: 1 }, lastTryAt: new Date() };
      if (!r) { await this.db.kayanReturn.update({ where: { returnId: row.returnId }, data: base }); await this.logOp(act, 'return', number, 'sent', null, 'المرتجع اتبعت للمروه، ولسه مفيش رد عليه.'); continue; }
      const status = r.status === 'SETTLING' ? 'PENDING' : String(r.status);
      await this.db.kayanReturn.update({ where: { returnId: row.returnId }, data: { ...base, status, returnNumber: r.returnNumber ?? null, reason: r.reason ?? null, message: r.message ?? null } });
      await this.logOp(act, 'return', number, status === 'SYNCED' ? 'ok' : status === 'PENDING' ? 'sent' : 'failed', r.reason ?? null, r.message ?? null);
    }
  }

  /**
   * A manager sends one return again, exactly as one sale is sent again. A
   * return the office needs a decision on is not retried here: that answer
   * comes from the office, not from pressing the button again.
   */
  async retryReturn(returnId: number) {
    const act = Number(await this.get(K.activity)) || 0;
    const row = await this.db.kayanReturn.findFirst({ where: { activityId: act, returnId } });
    if (!row) fail('المرتجع ده مش موجود في قائمة الإرسال.', 'حدّث الشاشة وحاول تاني.');
    if (row!.status === 'SYNCED') return { returnId, status: 'SYNCED', requeued: false };
    if (row!.status === 'DECISION') {
      fail('المرتجع ده مستني قرار من المكتب (صنف اتشال من المروه).', 'مش بيتبعت تاني من الكاشير؛ القرار من المكتب.');
    }
    await this.db.kayanReturn.update({ where: { returnId }, data: { status: 'PENDING', reason: null, message: null } });
    await audit(this.db, { action: 'kayan_retry_return', detail: `إعادة إرسال مرتجع واحد (${returnId})` });
    return { returnId, status: 'PENDING', requeued: true };
  }
}
