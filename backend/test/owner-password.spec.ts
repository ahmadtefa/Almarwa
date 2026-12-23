import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { networkInterfaces } from 'node:os';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * كلمة سر المالك الافتراضية بتقفل الشبكة. المهم هنا إن الطريق اللي الرسالة بتقوله ميعملش حلقة:
 * صاحب المحل بيغيّر كلمة سرّه من شاشة المستخدمين، والشبكة لازم تفضل مفتوحة — مش ترجع تقفل تاني.
 * وأي حساب مالك تاني لسه على الافتراضية بيقفلها، والبرنامج بيقول أي حساب هو.
 */
function lanAddress(): string {
  for (const list of Object.values(networkInterfaces())) {
    for (const a of list ?? []) if (a.family === 'IPv4' && !a.internal) return a.address;
  }
  throw new Error('مفيش عنوان شبكة على الجهاز ده، فمش ممكن نتأكد إن الطلبات من برّه بتترفض.');
}

describe('the owner password and the shop network', () => {
  let app: INestApplication;
  let port = 0;
  let lan = '';
  const hdr = { headers: { 'x-activity': '1' } };
  const fromLan = (p: string, init: any = hdr) => fetch(`http://${lan}:${port}${p}`, init);

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication();
    await app.listen(0, '0.0.0.0');
    port = (app.getHttpServer().address() as any).port;
    lan = lanAddress();
  });
  afterAll(async () => { await app.close(); });

  beforeEach(async () => {
    const db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit(); // محل جديد: مالك واحد على كلمة السر الافتراضية
  });

  const signIn = (password = 'admin1234') => request(app.getHttpServer()).post('/auth/login').send({ username: 'admin', password }).expect(201);
  const users = async (token: string) => (await request(app.getHttpServer()).get('/users').set({ Authorization: `Bearer ${token}` }).expect(200)).body as any[];
  const ownerId = async (token: string) => (await users(token)).find(u => u.role === 'OWNER').id;

  /** المحل بعد أول يوم: صاحب المحل غيّر كلمة السر من شاشة الدخول، فالشبكة مفتوحة. */
  const shopAfterSetup = async () => {
    const l = await signIn();
    await request(app.getHttpServer()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` })
      .send({ oldPassword: 'admin1234', newPassword: 'first2026x' }).expect(201);
    expect((await fromLan('/ping')).status).toBe(200);
    return (await signIn('first2026x')).body.token as string;
  };

  it('changing his own password again from the users screen keeps the network open, so the message cannot send him in a loop', async () => {
    const token = await shopAfterSetup();

    await request(app.getHttpServer()).put(`/users/${await ownerId(token)}`).set({ Authorization: `Bearer ${token}` })
      .send({ password: 'second2026x' }).expect(200);

    expect((await fromLan('/ping')).status).toBe(200);
    await signIn('second2026x');
  });

  it('a second owner still on the shipped password holds the network shut, and the list says which account it is', async () => {
    const token = await shopAfterSetup();

    await request(app.getHttpServer()).post('/users').set({ Authorization: `Bearer ${token}` })
      .send({ username: 'son', password: 'son2026x1234', fullName: 'ابن صاحب المحل', role: 'OWNER', job: 'OWNER' }).expect(201);

    expect((await fromLan('/ping')).status).toBe(403);
    const second = (await users(token)).find(u => u.username === 'son');
    expect(second.mustChangePassword).toBe(true); // الشاشة بتعرضها جنب الحساب
  });

  it('a stopped account cannot hold the network shut', async () => {
    const token = await shopAfterSetup();
    const made = await request(app.getHttpServer()).post('/users').set({ Authorization: `Bearer ${token}` })
      .send({ username: 'son', password: 'son2026x1234', fullName: 'ابن صاحب المحل', role: 'OWNER', job: 'OWNER' }).expect(201);
    expect((await fromLan('/ping')).status).toBe(403);

    await request(app.getHttpServer()).put(`/users/${made.body.id}`).set({ Authorization: `Bearer ${token}` }).send({ active: false }).expect(200);
    expect((await fromLan('/ping')).status).toBe(200);
  });

  it('the shipped password itself is refused when it is typed in the users screen', async () => {
    const token = await shopAfterSetup();
    await request(app.getHttpServer()).put(`/users/${await ownerId(token)}`).set({ Authorization: `Bearer ${token}` })
      .send({ password: 'admin1234' }).expect(400);
    await signIn('first2026x'); // كلمة السر ما اتغيرتش
  });
});
