import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { forgetIdleCache } from '../src/auth/sessions';

/** قفل الجلسة بالخمول: تابلت اتساب مفتوح ما يبيعش باسم حد تاني، والمدة من الإعدادات. */
describe('session idle lock', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '', userId = 0;
  const au = () => ({ Authorization: `Bearer ${tok}` });
  const jtiOf = (t: string) => JSON.parse(Buffer.from(t.split('.')[1], 'base64').toString()).jti as string;

  /** يرجّع وقت الجلسة لورا كأن صاحبها مالمسش الشاشة من مدة */
  async function ageSession(minutes: number) {
    const key = `sessionsLive:${userId}`;
    const r = await db.setting.findUnique({ where: { key } });
    const list = JSON.parse(r!.value);
    const jti = jtiOf(tok);
    const value = JSON.stringify(list.map(([id, at]: any) => [id, id === jti ? Date.now() - minutes * 60_000 : at]));
    await db.setting.update({ where: { key }, data: { value } });
  }

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "AuditLog","SaleLine","Sale","Shift","Item","Party","PartyEntry","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    tok = l.body.token;
    if (l.body.mustChangePassword) {
      await request(h).post('/auth/change-password').set(au()).send({ oldPassword: 'admin1234', newPassword: 'Almarwa-2026-x' }).expect(201);
      tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'Almarwa-2026-x' })).body.token;
    }
    userId = JSON.parse(Buffer.from(tok.split('.')[1], 'base64').toString()).sub;
  });
  afterAll(async () => { await app.close(); });

  it('a session with no movement for longer than the setting is closed, and says so', async () => {
    await ageSession(31); // الافتراضي ٣٠ دقيقة
    const r = await request(h).get('/items').set(au());
    expect(r.status).toBe(401);
    expect(r.body.message).toContain('اتقفلت');
    expect(r.body.fix).toContain('كلمة السر');
  });

  it('moving on the screen keeps it open, and the clock starts again from the last move', async () => {
    await request(h).post('/auth/login').send({ username: 'admin', password: 'Almarwa-2026-x' }).expect(201).then(r => { tok = r.body.token; });
    await ageSession(20); // أقل من المدة
    await request(h).get('/items').set(au()).expect(200);
    await ageSession(20); // ٢٠ دقيقة من آخر حركة، لسه أقل من ٣٠
    await request(h).get('/items').set(au()).expect(200);
  });

  it('the owner can shorten the lock from the settings, and a bad value is refused with the fix', async () => {
    await request(h).put('/settings').set(au()).send({ sessionIdleMinutes: '5' }).expect(200);
    forgetIdleCache();
    expect((await request(h).get('/settings').set(au()).expect(200)).body.sessionIdleMinutes).toBe('5');
    await ageSession(6);
    expect((await request(h).get('/items').set(au())).status).toBe(401);
    // دخول جديد بعد ما الجلسة اتقفلت، وبعدين نجرب قيمة غلط
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'Almarwa-2026-x' })).body.token;
    const bad = await request(h).put('/settings').set(au()).send({ sessionIdleMinutes: '2' });
    expect(bad.status).toBe(400);
    expect(bad.body.fix).toContain('5');
  });
});
