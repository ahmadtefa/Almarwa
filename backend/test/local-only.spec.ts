import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { networkInterfaces } from 'node:os';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { isLocalAddress } from '../src/common/net';

/**
 * أول ساعة في المحل: البرنامج لسه بكلمة سر المالك اللي جاية مع التثبيت، فمش بيرد على أي جهاز تاني على الشبكة
 * لحد ما المالك يغيّرها. البرنامج نفسه على جهاز المحل (127.0.0.1) شغال عادي، وشاشة العرض كمان.
 */
const local = (a?: string | null) => isLocalAddress(a);

/** عنوان الجهاز على الشبكة، عشان الطلب يطلع من برّه 127.0.0.1 زي ما بيحصل في المحل. */
function lanAddress(): string {
  for (const list of Object.values(networkInterfaces())) {
    for (const a of list ?? []) if (a.family === 'IPv4' && !a.internal) return a.address;
  }
  throw new Error('مفيش عنوان شبكة على الجهاز ده، فمش ممكن نتأكد إن الطلبات من برّه بتترفض.');
}

describe('isLocalAddress', () => {
  it('counts this PC, in every form Node reports it', () => {
    expect(local('127.0.0.1')).toBe(true);
    expect(local('::1')).toBe(true);
    expect(local('::ffff:127.0.0.1')).toBe(true);
    expect(local(' 127.0.0.1 ')).toBe(true);
  });
  it('counts every other device on the network as outside', () => {
    expect(local('192.168.1.20')).toBe(false);
    expect(local('::ffff:192.168.1.20')).toBe(false);
    expect(local('10.0.0.5')).toBe(false);
    expect(local(undefined)).toBe(false);
    expect(local('')).toBe(false);
  });
});

describe('the shop before the owner picks a password', () => {
  let app: INestApplication;
  let port = 0;
  let lan = '';

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication();
    await app.listen(0, '0.0.0.0'); // على الشبكة زي البرنامج الحقيقي، مش على 127.0.0.1 بس
    port = (app.getHttpServer().address() as any).port;
    lan = lanAddress();
    const db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
  });
  afterAll(async () => { await app.close(); });

  // النشاط 1 جاهز من global-setup، والبرنامج بيقراه من الهيدر زي التطبيق
  const hdr = { headers: { 'x-activity': '1' } };
  const fromLan = (p: string, init: any = hdr) => fetch(`http://${lan}:${port}${p}`, init);
  const fromPc = (p: string, init: any = hdr) => fetch(`http://127.0.0.1:${port}${p}`, init);

  it('answers this PC as usual, and refuses the network with a message that says what to do', async () => {
    expect((await fromPc('/display/live')).status).toBe(200);

    const refused = await fromLan('/display/live');
    expect(refused.status).toBe(403);
    const body = await refused.json();
    expect(body.what).toContain('كلمة سر المالك الافتراضية');
    expect(body.fix).toContain('غيّر كلمة سر المالك');
  });

  it('refuses the network even on sign-in and on the shop status', async () => {
    expect((await fromLan('/auth/switch-users')).status).toBe(403);
    const login = await fromLan('/auth/login', { method: 'POST', headers: { 'content-type': 'application/json', 'x-activity': '1' }, body: JSON.stringify({ username: 'admin', password: 'admin1234' }) });
    expect(login.status).toBe(403);
    expect((await fromLan('/setup/status')).status).toBe(403);
  });

  it('opens the network the moment the owner changes the password', async () => {
    const l = await request(app.getHttpServer()).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    await request(app.getHttpServer()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` })
      .send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);

    expect((await fromLan('/display/live')).status).toBe(200);
    expect((await fromLan('/ping')).status).toBe(200);
  });
});
