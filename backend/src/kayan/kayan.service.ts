import { Injectable, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { randomBytes } from 'node:crypto';
import * as bcrypt from 'bcryptjs';
import { PrismaService } from '../prisma.service';
import { fail } from '../common/errors';
import { audit } from '../common/audit';
import { activityId, runInActivity } from '../common/activity-context';
import { normalizeServerUrl, overwriteNote, toKayanSale, toPiasters } from './kayan-map';

/** Settings keys. All of them empty = Lite is not connected and behaves exactly as it always did. */
const K = {
  server: 'kayanServer', device: 'kayanDevice', user: 'kayanUser', pass: 'kayanPass', activity: 'kayanActivity',
  company: 'kayanCompanyId', lastSync: 'kayanLastSync', lastError: 'kayanLastError', lastSaleId: 'kayanLastSaleId',
  overwrites: 'kayanOverwrites', connected: 'kayanConnected',
} as const;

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
@Injectable()
export class KayanService implements OnModuleInit, OnModuleDestroy {
  constructor(private db: PrismaService) {}
  private timer?: NodeJS.Timeout;
  private busy = false;
  private access = '';
  /** For tests: replace the network. */
  fetcher: typeof fetch = (...a) => fetch(...a);

  onModuleInit() {
    if (process.env.NODE_ENV === 'test' || process.env.KAYAN_SYNC === 'off') return;
    this.timer = setInterval(() => { void this.sync().catch(() => undefined); }, 30_000);
    this.timer.unref?.();
  }
  onModuleDestroy() { if (this.timer) clearInterval(this.timer); }

  private async get(key: string): Promise<string> { return (await this.db.setting.findUnique({ where: { key } }))?.value ?? ''; }
  private async put(key: string, value: string) { await this.db.setting.upsert({ where: { key }, update: { value }, create: { key, value } }); }

  async configured(): Promise<boolean> { return (await this.get(K.server)) !== ''; }

  // ───────────────────────────────────────────────────────────── network ──

  private async call(method: string, path: string, body?: unknown, auth = true): Promise<any> {
    const base = await this.get(K.server);
    const run = async () => {
      const res = await this.fetcher(`${base}${path}`, {
        method,
        headers: { 'content-type': 'application/json', ...(auth && this.access ? { authorization: `Bearer ${this.access}` } : {}) },
        body: body === undefined ? undefined : JSON.stringify(body),
        signal: AbortSignal.timeout(15_000),
      });
      const text = await res.text();
      let json: any = null;
      try { json = text ? JSON.parse(text) : null; } catch { /* not json */ }
      return { status: res.status, json };
    };
    let r = await run();
    if (r.status === 401 && auth) { await this.login(); r = await run(); }
    if (r.status >= 400) {
      const msg = (Array.isArray(r.json?.message) ? r.json.message.join(' ') : r.json?.message) ?? `HTTP ${r.status}`;
      throw Object.assign(new Error(String(msg)), { status: r.status, code: r.json?.code });
    }
    return r.json;
  }

  private async login() {
    const user = await this.get(K.user), pass = await this.get(K.pass);
    const r = await this.call('POST', '/auth/login', { username: user, password: pass }, false);
    if (typeof r?.accessToken !== 'string') throw new Error('السيرفر لم يعطِ جلسة دخول.');
    this.access = r.accessToken;
  }

  // ─────────────────────────────────────────────────────────────── pair ──

  /** One-time pairing with the code the administrator read off KAYAN's devices screen. Saves nothing if it fails. */
  async pair(server: string, deviceCode: string, pairingCode: string) {
    const url = normalizeServerUrl(server);
    if (!url) fail('عنوان السيرفر غير صحيح.', 'اكتب العنوان زي 192.168.1.20:3000.');
    if (!String(deviceCode ?? '').trim() || !String(pairingCode ?? '').trim()) fail('كود الجهاز وكود التهيئة مطلوبين.', 'خدهم من شاشة أجهزة نقاط البيع في المروه.');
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
    await this.put(K.overwrites, '[]');
    await this.put(K.lastError, '');
    await audit(this.db, { action: 'kayan_pair', detail: `ربط لايت بسيرفر المروه (${url})` });
    await this.sync();
    return this.status();
  }

  /** Forget the connection. Local items, users and sales stay exactly as they are. */
  async unpair() {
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
    const [pending, failed, decisions] = await Promise.all([
      this.db.kayanSale.count({ where: { activityId: act, status: 'PENDING' } }),
      this.db.kayanSale.count({ where: { activityId: act, status: { in: ['HELD', 'REFUSED'] } } }),
      this.db.kayanSale.count({ where: { activityId: act, status: 'DECISION' } }),
    ]);
    return { configured: true, connected: (await this.get(K.connected)) === '1', pending, failed, decisions, lastSync: (await this.get(K.lastSync)) || null };
  }

  /** The settings screen (manager only). */
  async status() {
    const base = await this.state();
    if (!base.configured) return base;
    const act = Number(await this.get(K.activity)) || 0;
    const queue = await this.db.kayanSale.findMany({ where: { activityId: act, status: { not: 'SYNCED' } }, orderBy: { saleId: 'asc' }, take: 50 });
    let overwrites: string[] = [];
    try { overwrites = JSON.parse((await this.get(K.overwrites)) || '[]'); } catch { /* keep empty */ }
    return { ...base, server: await this.get(K.server), device: await this.get(K.device), lastError: (await this.get(K.lastError)) || null, queue, overwrites };
  }

  // ─────────────────────────────────────────────────────────────── sync ──

  /** Pull the catalogue and cashiers, then push the sales. Safe to call at any time: one run at a time, never throws. */
  async sync() {
    if (this.busy || !(await this.configured())) return this.state();
    this.busy = true;
    const act = Number(await this.get(K.activity)) || 0;
    try {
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

  private async pull(act: number) {
    const boot = await this.call('GET', '/pos/bootstrap');
    if (boot?.company?.id) await this.put(K.company, String(boot.company.id));
    const notes: string[] = [];
    const maps = await this.db.kayanItem.findMany({ where: { activityId: act } });
    const byKayan = new Map(maps.map(m => [m.kayanId, m.itemId]));
    const stock = new Map<string, number>((boot.stock ?? []).map((s: any) => [String(s.itemId), Math.round(Number(s.quantity))]));
    for (const k of boot.items ?? []) {
      const price = toPiasters(k.salePrice);
      const barcode = k.barcode ? String(k.barcode) : null;
      const active = k.isActive !== false;
      let itemId = byKayan.get(k.id);
      let item = itemId ? await this.db.item.findUnique({ where: { id: itemId } }) : null;
      if (!item && barcode) item = await this.db.item.findFirst({ where: { barcode } });
      if (!item) {
        const created = await this.db.item.create({ data: { activityId: act, name: k.nameAr || k.nameEn || k.code, barcode, pricePiasters: price, active, stock: stock.get(k.id) ?? 0 } });
        itemId = created.id;
      } else {
        itemId = item.id;
        if (item.pricePiasters !== price) notes.push(overwriteNote(item.name, 'السعر', String(item.pricePiasters / 100), String(price / 100)));
        const name = k.nameAr || k.nameEn || item.name;
        if (item.name !== name) notes.push(overwriteNote(item.name, 'الاسم', item.name, name));
        await this.db.item.update({ where: { id: item.id }, data: { name, pricePiasters: price, active, ...(barcode && item.barcode !== barcode ? { barcode } : {}) } });
      }
      if (!byKayan.has(k.id)) await this.db.kayanItem.create({ data: { activityId: act, kayanId: k.id, itemId: itemId! } }).catch(() => undefined);
    }
    // An item that is gone from KAYAN is closed on the till: it can no longer be sold here, so no new sale is made for
    // something the office deleted. Its old sales stay, named, in the queue for a person to decide on.
    const present = new Set<string>((boot.items ?? []).map((k: any) => String(k.id)));
    const gone = maps.filter(m => !present.has(m.kayanId));
    if (gone.length) {
      await this.db.item.updateMany({ where: { id: { in: gone.map(g => g.itemId) }, active: true }, data: { active: false } });
      notes.push(`${gone.length} صنف اتشال من المروه، فاتقفل على الكاشير ومبقاش يتباع.`);
    }
    for (const c of boot.cashiers ?? []) await this.takeCashier(c, notes);
    for (const c of boot.customers ?? []) await this.takeParty(c, act, notes);
    if (notes.length) {
      let old: string[] = [];
      try { old = JSON.parse((await this.get(K.overwrites)) || '[]'); } catch { /* start again */ }
      await this.put(K.overwrites, JSON.stringify([...notes, ...old].slice(0, 50)));
      for (const n of notes) await audit(this.db, { action: 'kayan_overwrite', detail: n });
    }
  }

  /**
   * A KAYAN customer becomes a Lite customer.
   *
   * The link is KAYAN's own id, so the same person is updated in place: a
   * corrected phone or a renamed customer never leaves a second row with the
   * old details. A customer the office added after the till last synced is
   * created here; one the office deactivated is closed, never deleted, because
   * his old sales still name him.
   */
  private async takeParty(c: any, act: number, notes: string[]) {
    const kid = String(c.id);
    const name = String(c.nameAr || c.nameEn || c.code || '').trim();
    if (!name) return;
    const phone = c.phone ? String(c.phone).trim() : null;
    const active = c.isActive !== false;
    const map = await this.db.kayanParty.findUnique({ where: { activityId_kayanId: { activityId: act, kayanId: kid } } });
    let party = map ? await this.db.party.findUnique({ where: { activityId_id: { activityId: act, id: map.partyId } } }) : null;
    if (!party && phone) {
      // Before the link existed the till may already have this customer by
      // phone: the office's number and the till's number are the same person.
      const digits = phone.replace(/\D/g, '');
      const candidates = await this.db.party.findMany({ where: { activityId: act, kind: 'CUSTOMER', phone: { not: null } } });
      party = candidates.find((row) => String(row.phone ?? '').replace(/\D/g, '') === digits) ?? null;
    }
    if (!party) {
      const created = await this.db.party.create({
        data: { activityId: act, kind: 'CUSTOMER', name, phone, active },
      });
      party = created;
    } else {
      const data: Record<string, unknown> = {};
      if (party.name !== name) {
        notes.push(overwriteNote(party.name, 'الاسم', party.name, name));
        data.name = name;
      }
      if ((party.phone ?? null) !== phone) {
        notes.push(overwriteNote(party.name, 'التليفون', party.phone ?? '—', phone ?? '—'));
        data.phone = phone;
      }
      if (party.active !== active) data.active = active;
      if (Object.keys(data).length) party = await this.db.party.update({ where: { activityId_id: { activityId: act, id: party.id } }, data });
    }
    if (!map) {
      await this.db.kayanParty.create({ data: { activityId: act, kayanId: kid, partyId: party.id } }).catch(() => undefined);
    } else if (map.partyId !== party.id) {
      await this.db.kayanParty.update({ where: { activityId_kayanId: { activityId: act, kayanId: kid } }, data: { partyId: party.id } });
    }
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
    const device = await this.get(K.device);
    // 1. every sale made since pairing becomes a row to send
    const from = Number(await this.get(K.lastSaleId)) || 0;
    const fresh = await this.db.sale.findMany({ where: { id: { gt: from }, returnOfId: null }, orderBy: { id: 'asc' }, take: 500, select: { id: true, number: true } });
    for (const s of fresh) await this.db.kayanSale.create({ data: { saleId: s.id, activityId: act, clientKey: `${device}-L${act}-${s.number}` } }).catch(() => undefined);
    if (fresh.length) await this.put(K.lastSaleId, String(fresh[fresh.length - 1].id));

    // 2. send what waits
    const waiting = await this.db.kayanSale.findMany({ where: { activityId: act, status: 'PENDING' }, orderBy: { saleId: 'asc' }, take: BATCH });
    if (!waiting.length) return;
    const maps = await this.db.kayanItem.findMany({ where: { activityId: act } });
    const kayanOf = new Map(maps.map(m => [m.itemId, m.kayanId]));
    const bodies: Array<{ row: (typeof waiting)[number]; body: Record<string, unknown> }> = [];
    for (const row of waiting) {
      const sale = await this.db.sale.findUnique({ where: { id: row.saleId }, include: { lines: true, party: true, user: true } });
      if (!sale) { await this.db.kayanSale.update({ where: { saleId: row.saleId }, data: { status: 'REFUSED', reason: 'LITE_SALE_MISSING', message: 'البيعة مش موجودة في لايت.' } }); continue; }
      if (sale.status !== 'POSTED') { await this.db.kayanSale.update({ where: { saleId: row.saleId }, data: { status: 'REFUSED', reason: 'LITE_SALE_NOT_POSTED', message: 'البيعة اتلغت قبل ما تتبعت.' } }); continue; }
      const m = toKayanSale({ ...sale, activityId: act, kayanCashierId: sale.user.kayanUserId }, device, id => kayanOf.get(id));
      if (!m.body) {
        await this.db.kayanSale.update({ where: { saleId: row.saleId }, data: { status: 'DECISION', message: 'الصنف ده اتشال من المروه. الفاتورة محفوظة ومستنية قرار من المكتب: الصنف يرجع ولا الفاتورة تتلغي؟', reason: 'KAYAN_ITEM_MISSING', tries: { increment: 1 }, lastTryAt: new Date() } });
        continue;
      }
      bodies.push({ row, body: m.body });
    }
    if (!bodies.length) return;
    const answer = await this.call('POST', '/pos/sales', { batchKey: `${device}-B${Date.now()}-${randomBytes(3).toString('hex')}`, sales: bodies.map(b => b.body) });
    const results = new Map<string, any>((answer?.sales ?? []).map((r: any) => [r.clientKey, r]));
    for (const { row } of bodies) {
      const r = results.get(row.clientKey);
      const base = { tries: { increment: 1 }, lastTryAt: new Date() };
      if (!r) { await this.db.kayanSale.update({ where: { saleId: row.saleId }, data: base }); continue; }
      const status = r.status === 'SETTLING' ? 'PENDING' : String(r.status);
      await this.db.kayanSale.update({ where: { saleId: row.saleId }, data: { ...base, status, invoiceNumber: r.invoiceNumber ?? null, reason: r.reason ?? null, message: r.message ?? null } });
    }
  }
}
