import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { normalizeName } from '../src/common/names';

describe('login names and passwords: Arabic, spaces, 6-character minimum', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '';
  const A = () => ({ Authorization: `Bearer ${tok}` });
  const login = (username: string, password: string) => request(h).post('/auth/login').send({ username, password });
  // the trial licence has 5 seats: stop the users made by earlier cases (their names still count for duplicates)
  const free = () => db.user.updateMany({ where: { username: { notIn: ['admin', 'أحمد علي'] } }, data: { active: false } });
  const mk = (b: any) => request(h).post('/users').set(A()).send({ fullName: 'اسم', role: 'CASHIER', ...b });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const first = (await login('admin', 'admin1234').expect(201)).body.token;
    await request(h).post('/auth/change-password').set({ Authorization: `Bearer ${first}` }).send({ oldPassword: 'admin1234', newPassword: 'مالك المحل' }).expect(201);
    tok = (await login('admin', 'مالك المحل').expect(201)).body.token;
  });
  afterAll(async () => { // leave the shared test database as it was found: a fresh owner with the default password
    await db.$executeRawUnsafe('TRUNCATE "Setting","User" RESTART IDENTITY CASCADE'); await app.get(AuthService).onModuleInit(); await app.close(); });

  it('the normaliser: alef, yaa, diacritics, tatweel, Arabic digits, spaces, case; ة and ه stay different', () => {
    expect(normalizeName('  أَحْمـد\u00A0  علي ')).toBe('احمد علي');
    expect(normalizeName('إيمان')).toBe('ايمان');
    expect(normalizeName('مصطفى')).toBe('مصطفي');
    expect(normalizeName('كاشير١٢٣')).toBe('كاشير123');
    expect(normalizeName('Mona.Ali')).toBe('mona.ali');
    expect(normalizeName('فاطمة')).not.toBe(normalizeName('فاطمه'));
  });

  it('an Arabic name with a space can be created and used to sign in; it is stored and shown as typed (spaces tidied)', async () => {
    const c = await mk({ username: ' أحمد\u00A0علي ', password: 'سر 1234567' }).expect(201);
    expect(c.body.username).toBe('أحمد علي');
    expect((await login('أحمد علي', 'سر 1234567').expect(201)).body.role).toBe('CASHIER');
  });

  it('signing in with «أحمد علي» also works when the stored name is «احمد علي», with extra spaces, NBSP and Arabic digits', async () => {
    expect((await login('احمد علي', 'سر 1234567')).status).toBe(201);
    expect((await login('  أحمد\u00A0\u00A0علي ', 'سر 1234567')).status).toBe(201);
    await mk({ username: 'كاشير٢', password: 'abcd123456' }).expect(201);
    expect((await login('كاشير2', 'abcd123456')).status).toBe(201);
    expect((await login('كاشير٢', 'abcd123456')).status).toBe(201);
  });

  it('an Arabic password with spaces works; spaces are part of it and are not trimmed', async () => {
    await free();
    await mk({ username: 'نور', password: 'س ص ع ف ج ح' }).expect(201);
    expect((await login('نور', 'س ص ع ف ج ح')).status).toBe(201);
    expect((await login('نور', 'س ص ع ف ')).status).toBe(401); // a trailing space is a different password
    expect((await login('نور', 'سصعفح')).status).toBe(401);
    await mk({ username: 'ليلى', password: 'ا ب ت ث ج ح ' }).expect(201); // 8 characters, the last is a space
    expect((await login('ليلى', 'ا ب ت ث ج ح ')).status).toBe(201);
  });

  it('5 characters is refused with a clear Arabic message; all spaces is refused; update and change-password follow the same rule', async () => {
    await free();
    const r = await mk({ username: 'قصير', password: 'abc' });
    expect(r.status).toBe(400); expect(r.body.message).toContain('قصيرة'); expect(JSON.stringify(r.body)).toContain('10');
    const sp = await mk({ username: 'فاضي', password: '        ' });
    expect(sp.status).toBe(400); expect(JSON.stringify(sp.body)).toContain('مسافات');
    const u = (await db.user.findFirst({ where: { username: 'نور' } }))!;
    await db.user.update({ where: { id: u.id }, data: { active: true } });
    expect((await request(h).put(`/users/${u.id}`).set(A()).send({ password: 'ab' })).status).toBe(400);
    expect((await request(h).put(`/users/${u.id}`).set(A()).send({ password: 'ab12345678' })).status).toBe(200);
    const t = (await login('نور', 'ab12345678')).body.token;
    const c = await request(h).post('/auth/change-password').set({ Authorization: `Bearer ${t}` }).send({ oldPassword: 'ab12345678', newPassword: 'xyz' });
    expect(c.status).toBe(400); expect(JSON.stringify(c.body)).toContain('10');
    await request(h).post('/auth/change-password').set({ Authorization: `Bearer ${t}` }).send({ oldPassword: 'ab12345678', newPassword: 'جديد1234567' }).expect(201);
    expect((await login('نور', 'جديد1234567')).status).toBe(201);
  });

  it('a duplicate after normalising is refused and says why', async () => {
    await free();
    for (const dup of ['احمد علي', 'أحمد  علي', 'إحمد علي ', 'ADMIN', 'Admin ']) {
      const r = await mk({ username: dup, password: 'abcd123456' });
      expect(r.status).toBe(400); expect(JSON.stringify(r.body)).toContain('موجود');
    }
  });

  it('PIN: set with Arabic digits at creation, matched with either kind of digits; a bad PIN is refused', async () => {
    await free();
    const made = (await mk({ username: 'بيع', password: 'abcd123456', pin: '٤٣٢١' }).expect(201)).body;
    expect((await request(h).post('/auth/switch').send({ userId: made.id, pin: '4321' })).status).toBe(201);
    expect((await request(h).post('/auth/switch').send({ userId: made.id, pin: '٤٣٢١' })).status).toBe(201);
    expect((await mk({ username: 'بيع٢', password: 'abcd123456', pin: '12' })).status).toBe(400);
    const e = (await request(h).put(`/users/${made.id}`).set(A()).send({ pin: '٩٩٩٩' }));
    expect(e.status).toBe(200);
    expect((await request(h).post('/auth/switch').send({ userId: made.id, pin: '9999' })).status).toBe(201);
  });

  // The owner's rule (Ahmed, 2026-12-07): a cashier never sees cost or profit. The tick is refused
  // for a cashier account on the server, so no screen, export or detail view can show it; a manager
  // keeps it. Hiding it only in the screen would leave it one request away.
  describe('the cost rule: a cashier never carries the cost tick', () => {
    it('refuses the tick on a new cashier account and stores nothing', async () => {
      await free();
      const before = await db.user.count();
      const r = await mk({ username: 'كاشير-تكلفة', password: 'abcd123456', job: 'CASHIER', perms: ['sell', 'return', 'cost'] });
      expect(r.status).toBe(400);
      expect(JSON.stringify(r.body)).toContain('كاشير');
      expect(await db.user.count()).toBe(before);
      expect(await db.user.findFirst({ where: { username: 'كاشير-تكلفة' } })).toBeNull();
    });

    it('refuses the same tick when an existing cashier is edited, and leaves the row as it was', async () => {
      await free();
      const made = (await mk({ username: 'كاشير-تكلفة-٢', password: 'abcd123456', job: 'CASHIER' }).expect(201)).body;
      const r = await request(h).put(`/users/${made.id}`).set(A()).send({ job: 'CASHIER', perms: ['sell', 'return', 'cost'] });
      expect(r.status).toBe(400);
      const row = await db.user.findUnique({ where: { id: made.id } });
      expect(String(row!.perms ?? '')).not.toContain('cost');
    });

    it('keeps the tick for a manager, so the rule is about the cashier only', async () => {
      await free();
      const made = (await mk({ username: 'مدير-تكلفة', password: 'abcd123456', job: 'MANAGER', perms: ['sell', 'reports', 'cost'] }).expect(201)).body;
      const listed = (await request(h).get('/users').set(A()).expect(200)).body.find((u: any) => u.id === made.id);
      expect(listed.perms).toContain('cost');
    });
  });
});
