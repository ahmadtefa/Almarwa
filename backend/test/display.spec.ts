import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

// شاشة العرض: الكاشير بيبعت الفاتورة، والتلفزيون بيقراها بالمفتاح
describe('customer display', () => {
  let app: INestApplication, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const h = () => app.getHttpServer();
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    const db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
  });
  afterAll(async () => { await app.close(); });

  it('the till pushes the bill, the screen reads it with its key', async () => {
    const push = await request(h()).post('/display/live').set(auth())
      .send({ shopName: 'المحل', items: [{ name: 'شاي', qty: '2', totalPiasters: 2000 }, { name: 'سكر', qty: '1', totalPiasters: 500 }], totalPiasters: 2500, lines: 2 })
      .expect(201);
    const key = push.body.key as string;
    expect(key).toMatch(/^[0-9a-f]{8}$/);
    expect(push.body.url).toBe(`/display?k=${key}`);

    // الشاشة من غير تسجيل دخول، بالمفتاح بس
    const read = await request(h()).get(`/display/live?k=${key}`).expect(200);
    expect(read.body.totalPiasters).toBe(2500);
    expect(read.body.items.map((x: any) => x.name)).toEqual(['شاي', 'سكر']);
    expect(read.body.idle).toBe(false);
  });

  it('without the right key the screen shows nothing', async () => {
    const bad = await request(h()).get('/display/live?k=deadbeef').expect(200);
    expect(bad.body.idle).toBe(true);
    expect(bad.body.items).toEqual([]);
    expect(bad.body.totalPiasters).toBe(0);
  });

  it('an empty bill is the welcome screen, and the page itself opens without a login', async () => {
    const push = await request(h()).post('/display/live').set(auth()).send({ items: [], totalPiasters: 0, lines: 0 }).expect(201);
    const read = await request(h()).get(`/display/live?k=${push.body.key}`).expect(200);
    expect(read.body.idle).toBe(true);
    const page = await request(h()).get('/display').expect(200);
    expect(page.headers['content-type']).toContain('text/html');
    expect(page.text).toContain('شاشة العرض');
  });
});
