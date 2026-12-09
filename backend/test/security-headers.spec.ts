import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { harden } from '../src/hardening';

/**
 * رؤوس الأمان على كل رد، وسقف لحجم أي طلب: نسخة احتياطية واحدة كبيرة مسموحة على مسار الاستيراد بس،
 * وأي طلب تاني فوق 5 ميجا بيترفض قبل ما يتقرا، فمش بيقدر يعلّق السيرفر ويوقف البيع.
 */
describe('security headers and body size', () => {
  let app: INestApplication, tok = '';
  const h = () => app.getHttpServer();
  const auth = () => ({ Authorization: `Bearer ${tok}`, 'x-activity': '1' });

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication();
    harden(app as any); // نفس اللي البرنامج بيعمله عند التشغيل
    await app.init();
    const db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` })
      .send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token; // الجلسة اللي غيّرت كلمة السر فضلت شغالة
  });
  afterAll(async () => { await app.close(); });

  it('every answer carries the three headers, on an open route and on a signed-in one', async () => {
    for (const r of [await request(h()).get('/ping').expect(200), await request(h()).get('/items').set(auth()).expect(200)]) {
      expect(r.headers['x-content-type-options']).toBe('nosniff');
      expect(r.headers['x-frame-options']).toBe('DENY');
      expect(r.headers['referrer-policy']).toBe('no-referrer');
    }
  });

  it('a body over 5 MB is refused before it is read, on a route that needs no sign-in too', async () => {
    const huge = { username: 'admin', password: 'x'.repeat(6 * 1024 * 1024) };
    await request(h()).post('/auth/login').send(huge).expect(413);
  });

  it('the backup import still takes a whole shop in one file', async () => {
    // 6 ميجا: أكبر من سقف أي مسار تاني، وأصغر من نسخة محل حقيقية
    const body = { data: 'x'.repeat(6 * 1024 * 1024) };
    const r = await request(h()).post('/backup/import').set(auth()).send(body);
    expect(r.status).not.toBe(413); // عدّى من قارئ الطلبات، وبعد كده اترفض لأنه مش ملف نسخة صحيح
    expect(r.status).toBeGreaterThanOrEqual(400);
  });

  it('a normal small body still works', async () => {
    await request(h()).post('/auth/login').send({ username: 'admin', password: 'newpass123' }).expect(201);
  });
});
