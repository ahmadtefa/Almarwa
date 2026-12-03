import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { mkdtempSync, readdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

// النسخة اليومية على فلاشة / فولدر خارجي: بتتنسخ، والفلاشة المش متوصلة بتنبه بالعربي ومبتفشلش النسخة
describe('daily backup to an external folder', () => {
  let app: INestApplication, tok = '', ext = '';
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    process.env.BACKUP_DIR = mkdtempSync(join(tmpdir(), 'almarwa-bk-'));
    ext = mkdtempSync(join(tmpdir(), 'almarwa-usb-'));
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    await app.get(PrismaService).$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
  });
  afterAll(async () => { await app.close(); });

  it('copies every backup to the folder the owner picked', async () => {
    await request(h()).put('/settings').set(A()).send({ backupExternalDir: ext }).expect(200);
    const made = await request(h()).post('/backup/now').set(A()).expect(201);
    expect(made.body.externalError).toBeNull();
    const there = readdirSync(ext).filter(f => /^almarwa-.*\.json\.gz$/.test(f));
    expect(there).toContain(made.body.file);
    const st = await request(h()).get('/backup/status').set(A()).expect(200);
    expect(st.body.externalDir).toBe(ext);
    expect(st.body.lastExternalError).toBeNull();
    expect(st.body.lastExternalOkAt).toBeTruthy();
  });

  it('a missing flash drive warns in Arabic and the backup itself still succeeds', async () => {
    const gone = join(ext, 'مش-موجود-الفلاشة-مش-متوصلة');
    await request(h()).put('/settings').set(A()).send({ backupExternalDir: gone }).expect(200);
    const made = await request(h()).post('/backup/now').set(A()).expect(201); // النسخة المحلية اتعملت عادي
    expect(made.body.file).toMatch(/^almarwa-a1-.*\.json\.gz$/);
    expect(made.body.externalError).toContain('مش موجود');
    const st = await request(h()).get('/backup/status').set(A()).expect(200);
    expect(st.body.lastExternalError).toContain('مش موجود');
    expect(st.body.lastExternalError).toContain('اختار فولدر تاني');
  });

  it('checks the folder before the owner relies on it', async () => {
    await request(h()).put('/settings').set(A()).send({ backupExternalDir: ext }).expect(200);
    const ok = await request(h()).post('/backup/external-check').set(A()).send({}).expect(201);
    expect(ok.body).toEqual({ ok: true, dir: ext });
    const bad = await request(h()).post('/backup/external-check').set(A()).send({ dir: join(ext, 'nope') });
    expect(bad.status).toBe(409);
    expect(bad.body.message).toContain('مش موجود');
    expect(bad.body.fix).toContain('وصّل الفلاشة');
    const none = await request(h()).put('/settings').set(A()).send({ backupExternalDir: '' }).expect(200);
    expect(none.body.backupExternalDir).toBe('');
    const off = await request(h()).post('/backup/external-check').set(A()).send({});
    expect(off.status).toBe(400);
    expect(off.body.fix).toContain('اختار الفولدر');
  });
});
