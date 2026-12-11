import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { generateKeyPairSync, randomBytes, sign, KeyObject } from 'node:crypto';
import { mkdtempSync, writeFileSync } from 'node:fs';
import { AppModule } from '../src/app.module';
import { PrismaService } from '../src/prisma.service';
import { AuthService } from '../src/auth/auth.service';
import { signLicenseState } from '../src/license/state-signature';

// Keys here are generated per test run; never a real key. Only the public half reaches the product.
const kp = generateKeyPairSync('ed25519');
const wrong = generateKeyPairSync('ed25519');
const b64 = (v: string) => Buffer.from(v).toString('base64url');
function issue(priv: KeyObject, payload: any, prefix = 'ALM1') {
  const text = `${prefix}.${b64(JSON.stringify(payload))}`;
  return `${text}.${sign(null, Buffer.from(text), priv).toString('base64url')}`;
}
const kid = () => 'key_' + randomBytes(6).toString('hex');
const base = (type: string, licenseId: string) => ({ v: 1, keyId: kid(), type, licenseId, issuedAt: new Date().toISOString(), machineId: null, term: null, seats: null, state: null });

describe('ALM1 licence', () => {
  let app: INestApplication, db: PrismaService, tok = '', machineId = '';
  const h = () => app.getHttpServer();
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const activate = (code: string) => request(h()).post('/license/activate').set(auth()).send({ code });
  const status = async () => (await request(h()).get('/license').set(auth())).body;

  beforeAll(async () => {
    const dir = mkdtempSync('/tmp/almarwa-lic-');
    writeFileSync(`${dir}/public-key.pem`, kp.publicKey.export({ type: 'spki', format: 'pem' }));
    process.env.ALMARWA_PUBLIC_KEY_FILE = `${dir}/public-key.pem`;
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "StockMove","SaleLine","Sale","Shift","Item","Category","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    machineId = (await status()).machineId;
  });
  afterAll(async () => { await app.close(); });

  it('starts as a 15-day trial, machine id and request code have the KAYAN shapes', async () => {
    const s = await status();
    expect(s.mode).toBe('trial'); expect(s.daysLeft).toBeGreaterThan(13);
    // the screen shows a date, not only a count: the trial's last day travels with the status
    expect(s.trialEndsAt).toBeTruthy();
    const trialEnds = new Date(s.trialEndsAt).getTime();
    expect(trialEnds).toBeGreaterThan(Date.now() + 13 * 86400_000);
    expect(trialEnds).toBeLessThan(Date.now() + 15 * 86400_000 + 60_000);
    expect(s.machineId).toMatch(/^KM-[0-9A-F]{4}(-[0-9A-F]{4}){3}$/);
    expect(s.keyId).toMatch(/^[0-9A-F]{16}$/);
    const rc = (await request(h()).get('/license/request').set(auth())).body.requestCode as string;
    const parts = rc.split('.');
    expect(parts[0]).toBe('ALMREQ1'); expect(parts.length).toBe(3);
    expect(JSON.parse(Buffer.from(parts[1], 'base64url').toString()).machineId).toBe(s.machineId);
  });

  it('refuses: KAYAN keys, malformed, forged, other machine', async () => {
    const mk = (extra: any) => ({ ...base('ACTIVATION', 'lic_refuse01'), machineId, term: { kind: 'MONTHS', months: 12 }, seats: { mode: 'CAP', value: 2 }, ...extra });
    const kayan = await activate(issue(kp.privateKey, mk({}), 'KYN1'));
    expect(kayan.status).toBe(400); expect(kayan.body.what).toContain('المروه');
    expect((await activate('garbage')).body.fix).toContain('ALM1');
    const forged = await activate(issue(wrong.privateKey, mk({})));
    expect(forged.body.what).toContain('غير صحيح');
    const other = await activate(issue(kp.privateKey, mk({ machineId: 'KM-AAAA-BBBB-CCCC-DDDD' })));
    expect(other.body.what).toContain('جهاز تاني'); expect(other.body.fix).toContain('كود الطلب');
    expect((await status()).mode).toBe('trial');
  });

  it('activation, replay refused, renewal extends remaining time, wrong licence refused, seats key', async () => {
    const act = issue(kp.privateKey, { ...base('ACTIVATION', 'lic_main0001'), machineId, term: { kind: 'MONTHS', months: 12 }, seats: { mode: 'CAP', value: 3 } });
    const r = await activate(act);
    expect(r.status).toBe(201); expect(r.body.mode).toBe('licensed'); expect(r.body.seats).toBe(3);
    expect(r.body.trialEndsAt).toBeNull(); // licensed: the trial date is gone, the licence date is what counts
    const before = new Date(r.body.expiresAt).getTime();
    expect((await activate(act)).body.what).toContain('اتستخدم قبل كده');
    const ren = await activate(issue(kp.privateKey, { ...base('RENEWAL', 'lic_main0001'), term: { kind: 'MONTHS', months: 6 } }));
    expect(new Date(ren.body.expiresAt).getTime()).toBeGreaterThan(before + 170 * 86400_000);
    const otherLic = await activate(issue(kp.privateKey, { ...base('RENEWAL', 'lic_other001'), term: { kind: 'MONTHS', months: 6 } }));
    expect(otherLic.body.what).toContain('ترخيص تاني');
    const inc = await activate(issue(kp.privateKey, { ...base('SEATS', 'lic_main0001'), seats: { mode: 'INCREASE', value: 2 } }));
    expect(inc.body.seats).toBe(5);
    const tooLow = await activate(issue(kp.privateKey, { ...base('SEATS', 'lic_main0001'), seats: { mode: 'CAP', value: 1 } }));
    expect(tooLow.status).toBe(201); // one active user (admin), a cap of 1 is allowed
    const perp = await activate(issue(kp.privateKey, { ...base('RENEWAL', 'lic_main0001'), term: { kind: 'PERPETUAL' } }));
    expect(perp.body.expiresAt).toBeNull(); expect(perp.body.daysLeft).toBeNull(); expect(perp.body.mode).toBe('licensed');
  });

  it('expired licence blocks writes with a fix-it message, reads still work, renewal brings it back', async () => {
    // ترخيص انتهى فعلاً: الحالة موقّعة بنفس مفتاح التنصيب، مش تعديل بإيد في الصف
    const st = JSON.parse((await db.setting.findUnique({ where: { key: 'licenseState' } }))!.value);
    st.state.expiresAt = '2020-01-01T00:00:00.000Z';
    st.sig = signLicenseState(st.state);
    await db.setting.update({ where: { key: 'licenseState' }, data: { value: JSON.stringify(st) } });
    await new Promise(r => setTimeout(r, 50));
    // status cache is 30 s; force a refresh through the controller (force=true)
    expect((await status()).mode).toBe('expired');
    const w = await request(h()).post('/items').set(auth()).send({ name: 'x', pricePiasters: 1 });
    expect(w.status).toBe(402); expect(w.body.fix).toContain('التفعيل');
    expect((await request(h()).get('/items').set(auth())).status).toBe(200);
    const back = await activate(issue(kp.privateKey, { ...base('RENEWAL', 'lic_main0001'), term: { kind: 'MONTHS', months: 1 } }));
    expect(back.body.mode).toBe('licensed');
  });
});
