import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import * as bcrypt from 'bcryptjs';
import { AppModule } from '../src/app.module';
import { PrismaService } from '../src/prisma.service';

/** A brand-new shop must be able to add its first item: no activity, and no manual setup step. */
describe('the first activity of a new shop', () => {
  let app: INestApplication, db: PrismaService, tok = '';
  const h = () => app.getHttpServer();
  const auth = () => ({ Authorization: `Bearer ${tok}` });

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    // the state of a shop straight out of the installer: no activity at all
    await db.$executeRawUnsafe('TRUNCATE "Activity" RESTART IDENTITY CASCADE');
    await db.user.updateMany({ where: { username: 'admin' }, data: { passwordHash: await bcrypt.hash('admin1234', 10), mustChangePassword: false } });
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    tok = l.body.token;
  });
  afterAll(async () => { await app.close(); });

  it('a shop with no activity is given its first one when the app asks, so the first item is never blocked', async () => {
    expect(await db.activity.count()).toBe(0);
    const r = await request(h()).get('/activities').set(auth());
    expect(r.status).toBe(200);
    expect(r.body.activities.length).toBe(1);
    expect(r.body.activities[0].name).toBe('المحل الرئيسي');
    expect(r.body.current).toBe(r.body.activities[0].id);
    const added = await request(h()).post('/items').set(auth()).set('x-activity', String(r.body.current)).send({ name: 'أول صنف', pricePiasters: 1500 });
    expect(added.status).toBe(201);
    // asking again does not create a second one
    const again = await request(h()).get('/activities').set(auth());
    expect(again.body.activities.length).toBe(1);
  });
});
