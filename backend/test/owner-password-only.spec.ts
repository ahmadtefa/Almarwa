import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * كلمة سر حساب صاحب المحل مابتتغيّرش من حساب تاني: مالك تاني (أو أي حد عنده صلاحية المستخدمين) يقدر يعدّل
 * بيانات المالك — الاسم، الإيقاف — لكن مش كلمة سرّه. المالك نفسه بيغيّرها عادي.
 */
describe('who may change the owner password', () => {
  let app: INestApplication, db: PrismaService, h: any;
  let owner = '', second = '', ownerId = 0, secondId = 0;
  let ownerPw = '', secondPw = '';
  const A = (t: string) => ({ Authorization: `Bearer ${t}` });
  const login = async (u: string, p: string) => {
    const l = await request(h).post('/auth/login').send({ username: u, password: p }).expect(201);
    if (l.body.mustChangePassword) await request(h).post('/auth/change-password').set(A(l.body.token)).send({ oldPassword: p, newPassword: p + 'x' }).expect(201);
    return (await request(h).post('/auth/login').send({ username: u, password: p + (l.body.mustChangePassword ? 'x' : '') })).body.token as string;
  };

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "Installment","InstallmentPlan","AuditLog","PartyEntry","SaleLine","Sale","StockMove","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    owner = await login('admin', 'admin1234');
    await request(h).post('/users').set(A(owner)).send({ username: 'son', password: 'son1234x1234', fullName: 'محمود', role: 'OWNER', job: 'OWNER' }).expect(201);
    second = await login('son', 'son1234x1234');
    // after the first sign-in the shipped password is replaced (the helper does it), so these are the real ones
    ownerPw = 'admin1234x';
    secondPw = 'son1234x1234x';
    const users = (await request(h).get('/users').set(A(owner)).expect(200)).body as any[];
    ownerId = users.find(u => u.username === 'admin').id;
    secondId = users.find(u => u.username === 'son').id;
  });
  afterAll(async () => { await app.close(); });

  it('another owner cannot set the first owner password', async () => {
    const r = await request(h).put(`/users/${ownerId}`).set(A(second)).send({ password: 'hacked12345' });
    expect(r.status).toBe(400);
    expect(r.body.message).toContain('صاحب المحل');
    await login('admin', ownerPw); // كلمة السر زي ما هي
  });

  it('the first owner cannot set the second owner password either', async () => {
    const r = await request(h).put(`/users/${secondId}`).set(A(owner)).send({ password: 'hacked45678' });
    expect(r.status).toBe(400);
    await login('son', secondPw);
  });

  it('name and stopping are still allowed, and each owner changes his own password', async () => {
    await request(h).put(`/users/${ownerId}`).set(A(second)).send({ fullName: 'أحمد القليتي' }).expect(200);
    await request(h).put(`/users/${ownerId}`).set(A(owner)).send({ password: 'newowner123' }).expect(200);
    await login('admin', 'newowner123');
    await request(h).put(`/users/${secondId}`).set(A(second)).send({ password: 'newson123456' }).expect(200);
    await login('son', 'newson123456');
  });
});
