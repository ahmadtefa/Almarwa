import { Injectable } from '@nestjs/common';
import { createHash, createPublicKey, randomUUID, verify } from 'node:crypto';
import { existsSync, readFileSync } from 'node:fs';
import { hostname } from 'node:os';
import { join } from 'node:path';
import { PrismaService } from '../prisma.service';
import { fail } from '../common/errors';

export const TRIAL_DAYS = 15;
export interface LicenseStatus { mode: 'trial' | 'licensed' | 'expired'; daysLeft: number; seats: number; expiresAt: string | null; machineId: string }

/**
 * Offline, device-bound activation. The vendor tool signs {machine, expiry, seats} with an Ed25519
 * private key (never shipped). The app only holds the public key (LICENSE_PUBLIC_KEY env or
 * license-public-key.txt next to the backend), so a customer cannot mint codes.
 */
@Injectable()
export class LicenseService {
  constructor(private db: PrismaService) {}
  private cache?: { at: number; s: LicenseStatus };

  private publicKey() {
    const pem = process.env.LICENSE_PUBLIC_KEY ?? (existsSync(join(__dirname, '../../license-public-key.txt')) ? readFileSync(join(__dirname, '../../license-public-key.txt'), 'utf8') : '');
    return pem.trim() ? createPublicKey(pem.trim()) : null;
  }

  private async setting(key: string, make?: () => string) {
    const r = await this.db.setting.findUnique({ where: { key } });
    if (r) return r.value;
    if (!make) return null;
    const v = make();
    await this.db.setting.upsert({ where: { key }, create: { key, value: v }, update: {} });
    return (await this.db.setting.findUnique({ where: { key } }))!.value;
  }

  async machineId() {
    const raw = await this.setting('machineUuid', () => randomUUID());
    const h = createHash('sha256').update(`${hostname()}|${raw}`).digest('hex').slice(0, 16).toUpperCase();
    return h.match(/.{4}/g)!.join('-');
  }

  async status(force = false): Promise<LicenseStatus> {
    if (!force && this.cache && Date.now() - this.cache.at < 30_000) return this.cache.s;
    const machineId = await this.machineId();
    const code = await this.setting('licenseCode');
    let s: LicenseStatus;
    const lic = code ? this.check(code, machineId, false) : null;
    if (lic) {
      const daysLeft = Math.ceil((new Date(lic.exp).getTime() - Date.now()) / 86400_000);
      s = { mode: daysLeft > 0 ? 'licensed' : 'expired', daysLeft: Math.max(daysLeft, 0), seats: lic.seats, expiresAt: lic.exp, machineId };
    } else {
      const start = new Date(await this.setting('trialStart', () => new Date().toISOString()) as string);
      const daysLeft = Math.ceil((start.getTime() + TRIAL_DAYS * 86400_000 - Date.now()) / 86400_000);
      s = { mode: daysLeft > 0 ? 'trial' : 'expired', daysLeft: Math.max(daysLeft, 0), seats: 2, expiresAt: null, machineId };
    }
    this.cache = { at: Date.now(), s };
    return s;
  }

  private check(code: string, machineId: string, throwing: boolean): { m: string; exp: string; seats: number } | null {
    const bad = (what: string, fixMsg: string) => { if (throwing) fail(what, fixMsg); return null; };
    const key = this.publicKey();
    if (!key) return bad('التفعيل غير مجهز على النسخة دي.', 'كلّم المورّد عشان يديك نسخة فيها مفتاح التفعيل.');
    const [p, sig] = code.trim().split('.');
    if (!p || !sig) return bad('كود التفعيل غير صحيح.', 'انسخ الكود كامل من غير مسافات زيادة.');
    let ok = false;
    try { ok = verify(null, Buffer.from(p), key, Buffer.from(sig, 'base64url')); } catch { ok = false; }
    if (!ok) return bad('كود التفعيل غير صحيح.', 'اتأكد إنك نسخته كامل، أو اطلب كود جديد من المورّد.');
    const d = JSON.parse(Buffer.from(p, 'base64url').toString());
    if (d.m !== machineId) return bad('الكود ده لجهاز تاني.', 'ابعت للمورّد كود الجهاز الظاهر في شاشة الترخيص واطلب كود جديد.');
    if (!(new Date(d.exp).getTime() > Date.now())) return bad('كود التفعيل منتهي.', 'اطلب كود تجديد من المورّد.');
    if (!Number.isInteger(d.seats) || d.seats < 1) return bad('كود التفعيل غير صحيح.', 'اطلب كود جديد من المورّد.');
    return d;
  }

  async activate(code: string) {
    const id = await this.machineId();
    this.check(code ?? '', id, true);
    await this.db.setting.upsert({ where: { key: 'licenseCode' }, create: { key: 'licenseCode', value: code.trim() }, update: { value: code.trim() } });
    return this.status(true);
  }
}
