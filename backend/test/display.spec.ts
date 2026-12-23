import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { __testOnlySetDefaultActivity } from '../src/common/activity-context';

/**
 * The customer screen (`/display`) opens in a browser that has no account and no activity
 * switcher: a TV or a tablet on the shop's network. This spec is the regression guard for
 * the bug the shop hit: the activity interceptor refused the page itself, so the browser
 * got `{"error":"Bad Request","statusCode":400}` instead of the screen.
 *
 * It also proves the guard was not simply removed: the cashier's push still needs its
 * activity, and only the key the push returns can read the cart back.
 */
describe('the customer display opens without an activity header', () => {
  let app: INestApplication, db: PrismaService, tok = '';
  const h = () => app.getHttpServer();
  const as = (a: number) => ({ Authorization: `Bearer ${tok}`, 'x-activity': String(a) });
  /** The jest setup adds `x-activity: 1` to every request; this is how a browser without it is sent. */
  const withoutActivity = async <T>(fn: () => Promise<T>): Promise<T> => {
    (globalThis as any).__noActivityHeader = true;
    try {
      return await fn();
    } finally {
      (globalThis as any).__noActivityHeader = false;
    }
  };

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication();
    await app.init();
    db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "Activity","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await db.$executeRawUnsafe(`INSERT INTO "Activity"(name) VALUES ('النشاط الأساسي')`);
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h())
      .post('/auth/change-password')
      .set({ Authorization: `Bearer ${l.body.token}` })
      .send({ oldPassword: 'admin1234', newPassword: 'newpass123' })
      .expect(201);
    tok = l.body.token;
    await db.setting.createMany({ data: [{ key: 'setupDone', value: '1' }], skipDuplicates: true });
  });

  afterAll(async () => {
    __testOnlySetDefaultActivity(1);
    await app.close();
  });

  it('serves the page to a browser that has no activity header', async () => {
    const r = await withoutActivity(() => request(h()).get('/display').expect(200));
    expect(r.headers['content-type']).toMatch(/text\/html/);
    expect(r.text).toContain('<!doctype html');
    expect(r.text).toContain('/display/live');
    // على الموبايل الصف بيتحوّل لعمودين عشان خانة السعر ما تتقطعش
    expect(r.text).toContain('max-width: 600px');
  });

  it('answers the screen poll with an empty screen, not a 400, when the key is unknown', async () => {
    const r = await withoutActivity(() => request(h()).get('/display/live?k=nosuchkey').expect(200));
    expect(r.body).toEqual({ ok: true, items: [], totalPiasters: 0, lines: 0, idle: true });
  });

  it('keeps the write guarded: a signed-in cashier still needs its activity to push', async () => {
    // بلا تسجيل دخول: 401 من الجارد قبل أي حاجة
    await withoutActivity(() => request(h()).post('/display/live').send({ totalPiasters: 100 }).expect(401));
    // وبتسجيل دخول من غير نشاط: نفس رفض الإنترسبتور اللي بيحمي كل كتابة
    const r = await withoutActivity(() =>
      request(h()).post('/display/live').set({ Authorization: `Bearer ${tok}` }).send({ totalPiasters: 100 }).expect(400));
    expect(String(r.body?.message ?? '')).toMatch(/نشاط/);
  });

  it('the key the cashier gets is the key the screen reads with, with no header at all', async () => {
    const pushed = await request(h())
      .post('/display/live')
      .set(as(1))
      .send({
        shopName: 'المحل',
        lines: 1,
        totalPiasters: 6500,
        items: [{ name: 'زيت عافية ٨٠٠ مل', qty: '1', totalPiasters: 6500 }],
      })
      .expect(201);
    const key = String(pushed.body?.key ?? '');
    expect(key).toMatch(/^[0-9a-f]{32}$/);

    // نفس اللينك اللي المودال بيعرضه: من غير أي هيدر ومن غير تسجيل دخول
    const read = await withoutActivity(() => request(h()).get(`/display/live?k=${key}`).expect(200));
    expect(read.body.idle).toBe(false);
    expect(read.body.totalPiasters).toBe(6500);
    expect(read.body.lines).toBe(1);
    expect(read.body.items[0].name).toBe('زيت عافية ٨٠٠ مل');

    // مفتاح تاني: الشاشة تفضل فاضية، يعني المفتاح هو الحماية
    const other = await withoutActivity(() => request(h()).get('/display/live?k=00000000').expect(200));
    expect(other.body.idle).toBe(true);
    expect(other.body.items).toEqual([]);
  });

  it('keeps the key it gave the shop: the same one comes back on the next push', async () => {
    const first = await request(h()).post('/display/live').set(as(1)).send({ totalPiasters: 100 }).expect(201);
    const second = await request(h()).post('/display/live').set(as(1)).send({ totalPiasters: 200 }).expect(201);
    expect(second.body.key).toBe(first.body.key);
    const read = await request(h()).get(`/display/live?k=${first.body.key}`).expect(200);
    expect(read.body.totalPiasters).toBe(200);
  });
  // البند اللي أحمد طلبه: عنوان قصير يتكتب على التلفزيون. الكود ٦ حروف، و`/tv` لوحده مابيعرضش
  // الشاشة — عشان أي جهاز على الشبكة مايشوفش فاتورة المحل من غير سر.
  it('a short /tv/<code> address jumps to the keyed screen, and /tv alone shows no invoice', async () => {
    const push = await request(h()).post('/display/live').set(as(1)).send({ totalPiasters: 1234, lines: 1, items: [{ name: 'شاي', qty: '1', totalPiasters: 1234 }] }).expect(201);
    const key = String(push.body.key);
    const short = String(push.body.short ?? '');
    expect(short).toMatch(/^\/tv\/[2-9a-z]{6}$/);

    // بلا هيدر النشاط خالص - ده اللي التلفزيون بيعمله فعلاً. قبل الإصلاح كان الإنترسبتور
    // بيرد 400 هنا، والتست كان بيعدّي لأنه بيتبعت له النشاط تلقائيًا.
    const jumped = await withoutActivity(() => request(h()).get(short).expect(302));
    expect(String(jumped.headers.location)).toBe(`/display?k=${key}`);

    // والشاشة بالمفتاح اللي الكود ودّى عليه بتقرا الفاتورة
    const read = await request(h()).get(`/display/live?k=${key}`).expect(200);
    expect(read.body.totalPiasters).toBe(1234);

    // /tv لوحده: صفحة بتقول اللينك فين، ومن غير أي مفتاح
    const hint = await withoutActivity(() => request(h()).get('/tv').expect(200));
    expect(String(hint.text)).toContain('محتاجة اللينك الكامل');
    expect(String(hint.text)).not.toContain(key);

    // وكود غلط أو مش موجود: 404، مفيش تسريب
    await withoutActivity(() => request(h()).get('/tv/zzzzzz').expect(404));
  });
});
