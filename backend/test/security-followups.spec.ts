import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { gzipSync } from 'node:zlib';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { harden } from '../src/hardening';

/**
 * البنود ٨-١١ من سجل المراجعة: مين يقدر ينشئ نشاط، ومين يشوف بصمة مفتاح الترخيص، ومين يقرا كود
 * كارت كاشير، وسقف حجم النسخة اللي بتتفك في الذاكرة.
 *
 * البند ٨ (النشاط) طلع **مش ثغرة**: الشيك جوه الهاندلر نفسه مش بديكوريتور، والاختبار هنا بيثبت
 * إنه شغال وبيقفل الباب على الكاشير.
 */
describe('the smaller findings, and the one that turned out to be a false alarm', () => {
  let app: INestApplication, db: PrismaService, owner = '', cashier = '';
  const h = () => app.getHttpServer();
  const as = (t: string) => ({ Authorization: `Bearer ${t}`, 'x-activity': '1' });

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication();
    harden(app as any); // نفس اللي السيرفر بيعمله: قارئ 200 ميجا لمسار الاستيراد
    await app.init();
    db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "Activity","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await db.$executeRawUnsafe(`INSERT INTO "Activity"(name) VALUES ('النشاط الأساسي')`);
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` })
      .send({ oldPassword: 'admin1234', newPassword: 'Almarwa-2026-shop' }).expect(201);
    owner = l.body.token;
    await request(h()).post('/users').set(as(owner))
      .send({ username: 'mona', password: 'Cashier-2026-x', fullName: 'منى', role: 'CASHIER' }).expect(201);
    await db.user.update({ where: { username: 'mona' }, data: { mustChangePassword: false } });
    const c = await request(h()).post('/auth/login').send({ username: 'mona', password: 'Cashier-2026-x' }).expect(201);
    cashier = c.body.token;
  });

  afterAll(async () => { await app.close(); });

  it('8. a cashier cannot create or rename an activity (the check lives in the handler, and it holds)', async () => {
    const made = await request(h()).post('/activities').set(as(cashier)).send({ name: 'فرع الكاشير' });
    expect(made.status).toBe(400);
    expect(String(made.body?.message ?? '')).toContain('المالك');
    const renamed = await request(h()).post('/activities/rename').set(as(cashier)).send({ id: 1, name: 'اسم جديد' });
    expect(renamed.status).toBe(400);
    // والمالك يقدر
    await request(h()).post('/activities').set(as(owner)).send({ name: 'فرع تاني' }).expect(201);
  });

  it('9. the vendor key fingerprint is the owner\'s, not every user\'s', async () => {
    const asOwner = await request(h()).get('/license').set(as(owner)).expect(200);
    expect(asOwner.body).toHaveProperty('keyId');
    const asCashier = await request(h()).get('/license').set(as(cashier)).expect(200);
    expect(asCashier.body).not.toHaveProperty('keyId');
    expect(asCashier.body).toHaveProperty('mode'); // شاشة «حول» لسه بتشتغل
  });

  it('10. reading a badge code back needs a till permission', async () => {
    await request(h()).get('/auth/badge-check?code=0000').set(as(cashier)).expect(200);
    // محاسب بلا بيع ولا مستخدمين: ممنوع
    await request(h()).post('/users').set(as(owner))
      .send({ username: 'hany', password: 'Accountant-2026', fullName: 'هاني', role: 'MANAGER', perms: ['reports'] }).expect(201);
    await db.user.update({ where: { username: 'hany' }, data: { mustChangePassword: false } });
    const hany = await request(h()).post('/auth/login').send({ username: 'hany', password: 'Accountant-2026' }).expect(201);
    const r = await request(h()).get('/auth/badge-check?code=0000').set(as(hany.body.token));
    expect(r.status).toBe(403);
  });

  it('7. HSTS rides the secure listener only, so the plain one the tunnel and the TVs use stays as it was', async () => {
    const plain = await request(h()).get('/ping');
    expect(plain.headers['strict-transport-security']).toBeUndefined();
    // المستمع الآمن بيوصل على نفس الإكسبريس بس على سوكيت مشفّر
    const { harden } = require('../src/hardening');
    const seen: any[] = [];
    const middlewares: any[] = [];
    harden({ use: (fn: any) => middlewares.push(fn), useBodyParser: () => {} } as any);
    middlewares[0]({ socket: { encrypted: true } }, { setHeader: (k: string, v: string) => seen.push([k, v]) }, () => {});
    expect(seen.find(x => x[0] === 'Strict-Transport-Security')?.[1]).toBe('max-age=31536000');
    const seen2: any[] = [];
    middlewares[0]({ socket: {} }, { setHeader: (k: string, v: string) => seen2.push([k, v]) }, () => {});
    expect(seen2.find(x => x[0] === 'Strict-Transport-Security')).toBeUndefined();
  });

  it('11. a file that unpacks to more than a backup can be is refused instead of eating the memory', async () => {
    // 600 ميجا أصفار بتتضغط في كيلوبايتات: قنبلة gzip
    const bomb = gzipSync(Buffer.alloc(520 * 1024 * 1024));
    const r = await request(h()).post('/backup/import').set(as(owner)).send({ data: bomb.toString('base64') });
    expect(r.status).toBe(400);
    expect(String(r.body?.message ?? '')).toContain('نسخة');
    // والنسخة الحقيقية لسه بتتقبل
    const made = await request(h()).post('/backup/now').set(as(owner)).expect(201);
    const back = await request(h()).get(`/backup/file/${made.body.file}`).set(as(owner)).expect(200);
    const real = Buffer.from(String(back.body.data), 'base64');
    await request(h()).post('/backup/import').set(as(owner)).send({ data: real.toString('base64') }).expect(201);
  });
});
