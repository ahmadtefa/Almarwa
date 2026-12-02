import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

describe('customer phone on the customers screen', () => {
  let app: INestApplication, tok = '';
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    const db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "PartyEntry","Party","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
  });
  afterAll(async () => { await app.close(); });

  it('stores one shape, refuses junk with the fix, refuses a second customer with the same number', async () => {
    const ok = await request(h()).post('/parties').set(A()).send({ name: 'عميل 1', phone: '+20 101 234 5678' }).expect(201);
    expect(ok.body.phone).toBe('01012345678');
    for (const bad of ['0101234', '12345678901', '0101abc5678']) {
      const r = await request(h()).post('/parties').set(A()).send({ name: 'عميل غلط', phone: bad });
      expect(r.status).toBe(400); expect(r.body.fix).toContain('11 رقم');
    }
    const dup = await request(h()).post('/parties').set(A()).send({ name: 'عميل 2', phone: '01012345678' });
    expect(dup.status).toBe(409); expect(dup.body.what).toContain('عميل 1');
    await request(h()).post('/parties').set(A()).send({ name: 'عميل بلا رقم' }).expect(201);
    await request(h()).post('/parties').set(A()).send({ name: 'مورد', kind: 'SUPPLIER', phone: '0223456789' }).expect(201);
  });
});
