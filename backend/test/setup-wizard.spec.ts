import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { __testOnlySetDefaultActivity } from '../src/common/activity-context';

// معالج الإعداد الأول: بيشتغل قبل ما التطبيق يختار نشاط، فمفيش نشاط في الطلب.
// لازم يقفل عند عميل جديد بدل ما يرجّع «مفيش نشاط مفتوح».
describe('the first-run setup wizard', () => {
  let app: INestApplication, tok = '';
  const h = () => app.getHttpServer();
  const auth = () => ({ Authorization: `Bearer ${tok}` });

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    const db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "Activity","PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await db.$executeRawUnsafe(`INSERT INTO "Activity"(name) VALUES ('المحل')`);
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    // The harness default is what used to hide this bug: with it set, a shop
    // query never met the "no activity" case the wizard meets at a new customer.
    __testOnlySetDefaultActivity(null);
  });
  afterAll(async () => { __testOnlySetDefaultActivity(1); await app.close(); });

  it('refuses to close before the shop has an item, and says what to do', async () => {
    const r = await request(h()).post('/setup/finish').set(auth());
    expect(r.status).toBe(400);
    expect(String(r.body.fix ?? r.body.message)).toContain('أصناف');
  });

  it('reads the shop and closes with no activity on the request', async () => {
    // The item is added the way the app adds it: with the activity on the request.
    await request(h()).post('/items').set({ ...auth(), 'x-activity': '1' }).send({ name: 'شاي', pricePiasters: 1000 }).expect(201);

    // The wizard itself sends no activity, exactly like the real app.
    const status = await request(h()).get('/setup/status').set(auth());
    expect(status.status).toBe(200);
    expect(status.body.itemsCount).toBe(1);

    const done = await request(h()).post('/setup/finish').set(auth());
    expect(done.status).toBe(201);
    expect(done.body.ok).toBe(true);
    expect(done.body.itemsCount).toBe(1);

    const again = await request(h()).get('/setup/status').set(auth()).expect(200);
    expect(again.body.setupDone).toBe(true);
  });
});
