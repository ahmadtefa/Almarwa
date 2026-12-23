import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

describe('PIN quick-switch (item 13, off by default: only users the owner gave a PIN)', () => {
  let app: INestApplication, db: PrismaService, tok = '', cashierId = 0;
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "AuditLog","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    cashierId = (await request(h()).post('/users').set(A()).send({ username: 'mona', password: 'mona1234567', fullName: 'منى', role: 'CASHIER', perms: ['sell'] }).expect(201)).body.id;
  });
  afterAll(async () => { await app.close(); });

  it('the owner sets and clears the PIN from the user edit, validated 3-8 digits', async () => {
    for (const bad of ['12', '123456789', '12a4']) {
      const r = await request(h()).put(`/users/${cashierId}`).set(A()).send({ pin: bad });
      expect(r.status).toBe(400); expect(r.body.fix).toContain('من 3 لـ 8');
    }
    // a short PIN is fine now: three digits is the floor
    await request(h()).put(`/users/${cashierId}`).set(A()).send({ pin: '123' }).expect(200);
    const ok = await request(h()).put(`/users/${cashierId}`).set(A()).send({ pin: '4321' }).expect(200);
    expect(ok.body.hasPin).toBe(true);
    expect((ok.body as any).pinHash).toBeUndefined();
    // the owner list shows who has a PIN without leaking it
    const list = (await request(h()).get('/users').set(A()).expect(200)).body;
    expect(list.find((x: any) => x.id === cashierId).hasPin).toBe(true);
    // clearing: empty string removes it
    await request(h()).put(`/users/${cashierId}`).set(A()).send({ pin: '' }).expect(200);
    expect((await request(h()).get('/users').set(A()).expect(200)).body.find((x: any) => x.id === cashierId).hasPin).toBe(false);
    await request(h()).put(`/users/${cashierId}`).set(A()).send({ pin: '4321' }).expect(200);
  });

  it('switch-users shows only active users with a PIN; the switch returns a working session', async () => {
    const tiles = (await request(h()).get('/auth/switch-users').expect(200)).body;
    expect(tiles).toEqual([{ id: cashierId, fullName: 'منى', role: 'CASHIER' }]);
    const r = await request(h()).post('/auth/switch').send({ userId: cashierId, pin: '4321' }).expect(201);
    expect(r.body).toMatchObject({ role: 'CASHIER', name: 'منى', mustChangePassword: false });
    expect(r.body.perms).toContain('sell');
    // the returned token really works (a cashier route: settings is reports-only)
    await request(h()).get('/parties?kind=CUSTOMER').set({ Authorization: `Bearer ${r.body.token}` }).expect(200);
    await request(h()).get('/users').set({ Authorization: `Bearer ${r.body.token}` }).expect(403);
  });

  it('a wrong PIN is refused with the fix and logged; a user with no PIN cannot switch', async () => {
    const bad = await request(h()).post('/auth/switch').send({ userId: cashierId, pin: '9999' });
    expect(bad.status).toBe(401); expect(bad.body.fix).toContain('كلمة المرور');
    const logged = await db.auditLog.findFirst({ where: { action: 'login_fail', detail: { contains: 'PIN' } } });
    expect(logged?.userName).toBe('منى');
    // the admin has no PIN: not in the tiles, and a direct switch call fails
    const admin = await db.user.findUniqueOrThrow({ where: { username: 'admin' } });
    expect((await request(h()).get('/auth/switch-users').expect(200)).body.map((x: any) => x.id)).not.toContain(admin.id);
    const noPin = await request(h()).post('/auth/switch').send({ userId: admin.id, pin: '1234' });
    expect(noPin.status).toBe(401);
  });

  it('a stopped user disappears from the tiles and cannot switch', async () => {
    await request(h()).put(`/users/${cashierId}`).set(A()).send({ active: false }).expect(200);
    expect((await request(h()).get('/auth/switch-users').expect(200)).body).toEqual([]);
    const r = await request(h()).post('/auth/switch').send({ userId: cashierId, pin: '4321' });
    expect(r.status).toBe(401); expect(r.body.what).toContain('موقوف');
    await request(h()).put(`/users/${cashierId}`).set(A()).send({ active: true }).expect(200);
  });
});
