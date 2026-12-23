import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { clientAddress, isLocalRequest } from '../src/common/net';

/**
 * الحماية اللي بتفرق بين «جهاز المحل» و«الإنترنت اللي ورا نفق».
 *
 * كل الطلبات في الـCI جاية من 127.0.0.1، وده بالظبط اللي بيحصل لما `cloudflared` يشتغل على
 * جهاز المحل: النفق بيوصل من localhost، فكل طلب من الإنترنت شكله «محلي». الاختبارات دي بتثبت
 * إن الطلب اللي معاه هيدر بروكسي بيتعامل كطلب خارجي، وإن كلمة السر الافتراضية ما بتفتحوش.
 */
describe('the tunnel is not mistaken for this PC', () => {
  const peer = (remoteAddress: string) => ({ socket: { remoteAddress }, headers: {} as Record<string, any> });

  it('a plain request from this PC is local, with its own address', () => {
    expect(isLocalRequest(peer('127.0.0.1'))).toBe(true);
    expect(clientAddress(peer('127.0.0.1'))).toBe('127.0.0.1');
  });

  it('a request carrying Cloudflare client header is remote, and its address is the client', () => {
    const req = { socket: { remoteAddress: '::ffff:127.0.0.1' }, headers: { 'cf-connecting-ip': '203.0.113.9' } };
    expect(isLocalRequest(req)).toBe(false);
    expect(clientAddress(req)).toBe('203.0.113.9');
  });

  it('a plain reverse proxy header is read the same way, first address wins', () => {
    const req = { socket: { remoteAddress: '127.0.0.1' }, headers: { 'x-forwarded-for': '198.51.100.7, 10.0.0.1' } };
    expect(isLocalRequest(req)).toBe(false);
    expect(clientAddress(req)).toBe('198.51.100.7');
  });

  it('a header typed by a machine on the network is ignored: the socket peer is the truth', () => {
    const req = { socket: { remoteAddress: '192.168.1.50' }, headers: { 'x-forwarded-for': '1.2.3.4' } };
    expect(isLocalRequest(req)).toBe(false);
    expect(clientAddress(req)).toBe('192.168.1.50');
  });
});

describe('the first-run lockdown holds through a tunnel, and the limits hold per account', () => {
  let app: INestApplication, db: PrismaService, tok = '';
  const h = () => app.getHttpServer();
  const TUNNEL = { 'cf-connecting-ip': '203.0.113.9' };

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication();
    await app.init();
    db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "Activity","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await db.$executeRawUnsafe(`INSERT INTO "Activity"(name) VALUES ('النشاط الأساسي')`);
    await app.get(AuthService).onModuleInit(); // the owner is created with the shipped password, mustChangePassword = true
  });

  afterAll(async () => { await app.close(); });

  it('a shop still on the shipped password answers this PC and refuses the tunnel', async () => {
    // من الجهاز نفسه: الدخول بكلمة السر الافتراضية شغال، وبعدها الشاشات بتفتح
    const login = await request(h()).post('/auth/login').set({ 'x-activity': '1' })
      .send({ username: 'admin', password: 'admin1234' }).expect(201);
    // /setup/status مسموح قبل تغيير كلمة المرور، فده اللي بيثبت إن الجهاز ده لسه بيرد
    const local = await request(h()).get('/setup/status').set({ 'x-activity': '1', Authorization: `Bearer ${login.body.token}` }).expect(200);
    expect(local.body).toBeTruthy();
    const tunnelled = await request(h()).get('/setup/status').set({ 'x-activity': '1', ...TUNNEL }).expect(403);
    expect(String(tunnelled.body?.message ?? '')).toContain('كلمة سر المالك الافتراضية');
  });

  it('the tunnel cannot even sign in with the shipped password', async () => {
    const r = await request(h()).post('/auth/login').set(TUNNEL).send({ username: 'admin', password: 'admin1234' }).expect(403);
    expect(String(r.body?.message ?? '')).toContain('كلمة سر المالك الافتراضية');
  });

  it('a weak password is refused, so the shop cannot "change" it to the same thing', async () => {
    const login = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    const t = login.body.token;
    for (const bad of ['admin1234', 'aaaaaaaaaa', 'short', '1234567890']) {
      const r = await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${t}`, 'x-activity': '1' })
        .send({ oldPassword: 'admin1234', newPassword: bad });
      expect([400, 422]).toContain(r.status);
    }
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${t}`, 'x-activity': '1' })
      .send({ oldPassword: 'admin1234', newPassword: 'Almarwa-2026-shop' }).expect(201);
    tok = t;
  });

  it('after a real password the tunnel is answered again', async () => {
    const r = await request(h()).post('/auth/login').set(TUNNEL).send({ username: 'admin', password: 'Almarwa-2026-shop' }).expect(201);
    expect(r.body.token).toBeTruthy();
  });

  it('ten wrong tries on one name lock that name even from ten different addresses', async () => {
    for (let i = 0; i < 10; i++) {
      await request(h()).post('/auth/login').set({ 'cf-connecting-ip': `203.0.113.${100 + i}` })
        .send({ username: 'admin', password: `wrong-${i}-password` }).expect(401);
    }
    // الكلمة الصح من عنوان جديد: الحساب نفسه مقفول، مش العنوان
    const r = await request(h()).post('/auth/login').set({ 'cf-connecting-ip': '198.51.100.44' })
      .send({ username: 'admin', password: 'Almarwa-2026-shop' }).expect(429);
    expect(String(r.body?.message ?? '')).toContain('محاولات');
  });

  it('the quick-switch list names nobody as the owner', async () => {
    await request(h()).post('/users').set({ Authorization: `Bearer ${tok}`, 'x-activity': '1' })
      .send({ username: 'mona', password: 'Cashier-2026-x', fullName: 'منى', role: 'CASHIER', pin: '135790' }).expect(201);
    const r = await request(h()).get('/auth/switch-users').expect(200);
    expect(Array.isArray(r.body)).toBe(true);
    expect(r.body.length).toBeGreaterThan(0);
    for (const tile of r.body) expect(Object.keys(tile).sort()).toEqual(['fullName', 'id']);
  });

  it('a new PIN must be four digits at least, and a three-digit one is refused', async () => {
    const bad = await request(h()).post('/users').set({ Authorization: `Bearer ${tok}`, 'x-activity': '1' })
      .send({ username: 'omar', password: 'Cashier-2026-y', fullName: 'عمر', role: 'CASHIER', pin: '123' });
    expect(bad.status).toBe(400);
    await request(h()).post('/users').set({ Authorization: `Bearer ${tok}`, 'x-activity': '1' })
      .send({ username: 'omar', password: 'Cashier-2026-y', fullName: 'عمر', role: 'CASHIER', pin: '123456' }).expect(201);
  });

  it('the display key is 128 bits, an old short key is replaced, and reads are throttled', async () => {
    const push = await request(h()).post('/display/live').set({ Authorization: `Bearer ${tok}`, 'x-activity': '1' })
      .send({ shopName: 'المحل', totalPiasters: 6500, lines: 1, items: [{ name: 'زيت', qty: '1', totalPiasters: 6500 }] })
      .expect(201);
    expect(String(push.body.key)).toMatch(/^[0-9a-f]{32}$/);

    // مفتاح من إصدار قديم (8 حروف) بيتغيّر في أول إرسال بعده
    await db.setting.update({ where: { key: 'displayKey:1' }, data: { value: '5cf6e69b' } });
    const again = await request(h()).post('/display/live').set({ Authorization: `Bearer ${tok}`, 'x-activity': '1' })
      .send({ totalPiasters: 100 }).expect(201);
    expect(String(again.body.key)).toMatch(/^[0-9a-f]{32}$/);
    expect(again.body.key).not.toBe('5cf6e69b');

    // القراءة بالمفتاح الجديد شغالة من غير حساب
    const read = await request(h()).get(`/display/live?k=${again.body.key}`).expect(200);
    expect(read.body.totalPiasters).toBe(100);

    // والتخمين بيتوقف: 240 قراءة في الدقيقة كفاية لأربع شاشات
    let limited = 0;
    for (let i = 0; i < 250; i++) {
      const r = await request(h()).get(`/display/live?k=${again.body.key}`).set({ 'cf-connecting-ip': '198.51.100.99' });
      if (r.status === 429) { limited += 1; break; }
    }
    expect(limited).toBe(1);
  });
});
