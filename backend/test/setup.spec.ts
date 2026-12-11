import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import * as bcrypt from 'bcryptjs';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { LicenseService } from '../src/license/license.service';
import { signLicenseState } from '../src/license/state-signature';

describe('first-run setup', () => {
  let app: INestApplication, db: PrismaService, tok = '';
  const h = () => app.getHttpServer();
  const auth = () => ({ Authorization: `Bearer ${tok}` });

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService);
    await db.setting.deleteMany({ where: { key: { in: ['setupDone', 'shopName', 'shopAddress', 'shopPhone'] } } });
    // another suite can leave a placeholder license state behind: give this machine a valid one
    const lic = await db.setting.findUnique({ where: { key: 'licenseState' } });
    let readable = !!lic;
    try { JSON.parse(lic?.value ?? ''); } catch { readable = false; }
    if (!readable) {
      const state = { licenseId: 'TEST', machineId: await app.get(LicenseService).machineId(), startsAt: new Date().toISOString(), expiresAt: null, seatLimit: 99, usedKeyIds: [] };
      const value = JSON.stringify({ v: 2, state, sig: signLicenseState(state) }); // الترخيص بقى موقّع: صف من غير توقيع مابيتقريش
      await db.setting.upsert({ where: { key: 'licenseState' }, create: { key: 'licenseState', value }, update: { value } });
    }
    // an empty shop, whatever the suite before this one left behind (children first: a sold item cannot be deleted)
    await db.$executeRawUnsafe('TRUNCATE "SaleReturnLine","SaleReturn","SaleLine","Sale","PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","StockAlert","ItemUnit","ItemImage","Item","Category","Shift","PartyEntry","Party","Expense" RESTART IDENTITY CASCADE');
    // whatever an earlier run left behind, this suite starts from the shipped default password
    await db.user.updateMany({ where: { username: 'admin' }, data: { passwordHash: await bcrypt.hash('admin1234', 10), mustChangePassword: false } });
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    tok = l.body.token;
    if (l.body.mustChangePassword) await db.user.updateMany({ where: { username: 'admin' }, data: { mustChangePassword: false } });
  });
  afterAll(async () => { await app.close(); });

  it('a fresh install reports itself not set up, with no items and the default owner password still in place', async () => {
    await db.user.updateMany({ where: { username: 'admin' }, data: { mustChangePassword: true } });
    const s = await request(h()).get('/setup/status').set(auth());
    expect(s.status).toBe(200);
    expect(s.body.setupDone).toBe(false);
    expect(s.body.itemsCount).toBe(0);
    expect(s.body.ownerMustChangePassword).toBe(true);
    await db.user.updateMany({ where: { username: 'admin' }, data: { mustChangePassword: false } });
  });

  it('the setup status is not readable without signing in', async () => {
    const r = await request(h()).get('/setup/status');
    expect(r.status).toBe(401);
  });

  it('the default password cannot be set again, and a real one clears the flag', async () => {
    const bad = await request(h()).post('/auth/change-password').set(auth()).send({ oldPassword: 'admin1234', newPassword: 'admin1234' });
    expect(bad.status).toBe(400);
    expect(bad.body.message).toContain('الافتراضية');
    const ok = await request(h()).post('/auth/change-password').set(auth()).send({ oldPassword: 'admin1234', newPassword: 'كلمةسر1234' });
    expect(ok.status).toBe(201);
    const s = await request(h()).get('/setup/status').set(auth());
    expect(s.body.ownerMustChangePassword).toBe(false);
    // put the known password back for the rest of the suite
    const again = await request(h()).post('/auth/change-password').set(auth()).send({ oldPassword: 'كلمةسر1234', newPassword: 'admin1234' });
    expect(again.status).toBe(400); // admin1234 is refused as a new password
    await db.user.updateMany({ where: { username: 'admin' }, data: { mustChangePassword: false } });
  });

  it('the shop details land in the settings the receipts read', async () => {
    const r = await request(h()).put('/setup/shop').set(auth()).send({ shopName: 'سوبر ماركت النور', shopAddress: 'شارع الجمهورية', shopPhone: '01000000000' });
    expect(r.status).toBe(200);
    const st = await request(h()).get('/settings').set(auth());
    expect(st.body.shopName).toBe('سوبر ماركت النور');
    expect(st.body.shopAddress).toBe('شارع الجمهورية');
  });

  it('setup cannot be closed while the shop has no items', async () => {
    const r = await request(h()).post('/setup/finish').set(auth()).send({});
    expect(r.status).toBe(400);
    expect(r.body.message).toContain('مفيش أصناف');
    expect(r.body.fix).toContain('أول صنف');
    expect((await request(h()).get('/setup/status').set(auth())).body.setupDone).toBe(false);
  });

  it('with one item in the program, setup closes and stays closed', async () => {
    await request(h()).post('/items').set(auth()).send({ name: 'شاي', pricePiasters: 2500, costPiasters: 2000, minStock: 0 });
    const r = await request(h()).post('/setup/finish').set(auth()).send({});
    expect(r.status).toBe(201);
    expect(r.body.itemsCount).toBe(1);
    expect((await request(h()).get('/setup/status').set(auth())).body.setupDone).toBe(true);
  });
});
