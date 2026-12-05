import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

describe('failed sign-ins lock out, for passwords and for return approval', () => {
  let app: INestApplication, db: PrismaService, h: any;
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
  });
  afterAll(async () => {
    await db.$executeRawUnsafe('TRUNCATE "Setting","User" RESTART IDENTITY CASCADE'); await app.get(AuthService).onModuleInit(); await app.close(); });

  it('five wrong passwords for one name lock it, even for the right password, with a 429', async () => {
    for (let i = 0; i < 5; i++) expect((await request(h).post('/auth/login').send({ username: 'admin', password: 'غلط' + i })).status).toBe(401);
    const locked = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    expect(locked.status).toBe(429);
  });

  it('the approver check locks after five wrong tries and the lock reaches the right password too', async () => {
    const auth = app.get(AuthService);
    for (let i = 0; i < 5; i++) await expect(auth.verifyApprover('admin', 'x' + i)).rejects.toMatchObject({ status: 403 });
    await expect(auth.verifyApprover('admin', 'admin1234')).rejects.toMatchObject({ status: 429 });
  });

  it('a password of five characters is refused now', async () => {
    const auth = app.get(AuthService);
    await expect(auth.createUser('قصيره', '12345', 'اسم')).rejects.toMatchObject({ status: 400 });
  });
});
