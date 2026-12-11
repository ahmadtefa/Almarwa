import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { generateKeyPairSync, randomBytes, sign, KeyObject } from 'node:crypto';
import { mkdtempSync, writeFileSync } from 'node:fs';
import { AppModule } from '../src/app.module';
import { PrismaService } from '../src/prisma.service';
import { AuthService } from '../src/auth/auth.service';
import { LicenseService } from '../src/license/license.service';
import { signLicenseState } from '../src/license/state-signature';

/**
 * صف الترخيص في الإعدادات بقى موقّع بمفتاح التنصيب: اللي يعدّله بإيده (يخليه دائم، أو يمدد الانتهاء) مابيفعلش
 * البرنامج، والحالة بترجع كأنها مش موجودة. والصف القديم اللي اتكتب قبل التحديث بيتوقّع مرة واحدة ويكمّل.
 * المفاتيح هنا بتتولد جوه الاختبار؛ مش مفتاح حقيقي.
 */
const kp = generateKeyPairSync('ed25519');
const b64 = (v: string) => Buffer.from(v).toString('base64url');
function issue(payload: any) {
  const text = `ALM1.${b64(JSON.stringify(payload))}`;
  return `${text}.${sign(null, Buffer.from(text), kp.privateKey as KeyObject).toString('base64url')}`;
}
const kid = () => 'key_' + randomBytes(6).toString('hex');

describe('the licence row is signed', () => {
  let app: INestApplication, db: PrismaService, tok = '', machineId = '';
  const h = () => app.getHttpServer();
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const status = async () => (await request(h()).get('/license').set(auth())).body;
  const row = async () => (await db.setting.findUnique({ where: { key: 'licenseState' } }))?.value ?? '';
  const setRow = (value: string) => db.setting.upsert({ where: { key: 'licenseState' }, create: { key: 'licenseState', value }, update: { value } });
  const activate = (code: string) => request(h()).post('/license/activate').set(auth()).send({ code });

  beforeAll(async () => {
    const dir = mkdtempSync('/tmp/almarwa-sig-');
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

  it('activation writes a signed row, and editing the row from outside changes nothing', async () => {
    const act = await activate(issue({ v: 1, keyId: kid(), type: 'ACTIVATION', licenseId: 'lic_sig0001', issuedAt: new Date().toISOString(), machineId, term: { kind: 'MONTHS', months: 1 }, seats: { mode: 'CAP', value: 5 }, state: null }));
    expect(act.status).toBe(201);
    expect((await status()).mode).toBe('licensed');

    const saved = JSON.parse(await row());
    expect(saved.v).toBe(2);
    expect(typeof saved.sig).toBe('string');

    // محاولة تفعيل بإيد: الصف نفسه زي ما هو، وبره الحالة الموقّعة حقل زيادة ما بيتقريش
    await setRow(JSON.stringify({ ...saved, mode: 'licensed', expiresAt: null }));
    expect((await status()).mode).toBe('licensed'); // الحالة الأصلية لسه هي اللي محسوبة
  });

  it('a hand edit inside the state is refused: the shop falls back to its trial', async () => {
    const saved = JSON.parse(await row());
    saved.state.expiresAt = null; // محاولة يخليه دائم، والتوقيع القديم زي ما هو
    await setRow(JSON.stringify(saved));
    expect((await status()).mode).toBe('trial');
    expect((await status()).licenseId).toBeNull();
  });

  it('a row written by hand with no signature is refused once the install has been signed', async () => {
    await setRow(JSON.stringify({ licenseId: 'fake', machineId, startsAt: new Date().toISOString(), expiresAt: null, seatLimit: 99, usedKeyIds: [] }));
    expect((await status()).mode).toBe('trial');
    expect((await status()).seats).toBe(5);
  });

  it('an install that activated before this build keeps its licence: the old row is signed once', async () => {
    await db.setting.deleteMany({ where: { key: { in: ['licenseState', 'licenseStateSigned'] } } });
    const old = { licenseId: 'lic_old00001', machineId, startsAt: new Date().toISOString(), expiresAt: null, seatLimit: 7, usedKeyIds: ['key_old'] };
    await setRow(JSON.stringify(old)); // الصف القديم: من غير غلاف ولا توقيع

    const first = await status();
    expect(first.mode).toBe('licensed');
    expect(first.seats).toBe(7);
    const rewritten = JSON.parse(await row());
    expect(rewritten.v).toBe(2);
    expect(rewritten.state.licenseId).toBe('lic_old00001');
    expect((await db.setting.findUnique({ where: { key: 'licenseStateSigned' } }))?.value).toBe('1');

    // الباب ده بيتقفل بعد أول مرة: صف قديم تاني مابيتوقّعش
    await setRow(JSON.stringify({ licenseId: 'lic_other01', machineId, startsAt: new Date().toISOString(), expiresAt: null, seatLimit: 99, usedKeyIds: [] }));
    expect((await status()).mode).toBe('trial');
  });

  it('a signed row that was moved to another machine does not count here', async () => {
    const other = { licenseId: 'lic_moved001', machineId: 'KM-0000-0000-0000-0000', startsAt: new Date().toISOString(), expiresAt: null, seatLimit: 9, usedKeyIds: [] };
    await setRow(JSON.stringify({ v: 2, state: other, sig: signLicenseState(other) }));
    const s = await status();
    expect(s.mode).toBe('trial');
    expect(s.machineId).toBe(machineId);
  });
});
