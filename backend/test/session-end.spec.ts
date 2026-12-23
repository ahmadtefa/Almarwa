import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * الجلسة بتتقفل على السيرفر مش في التطبيق بس: تغيير كلمة السر بيقفل الجلسات التانية، والخروج بيقفل جلسة
 * صاحبه كلها، والتوكن اللي اتنسخ من الجهاز مابيفضلش شغال 12 ساعة.
 */
describe('a session ends when the password changes or the user signs out', () => {
  let app: INestApplication;
  const h = () => app.getHttpServer();
  const probe = '/auth/badge-check?code=zzz'; // أي جلسة صحيحة بتعدي من هنا: مش محتاج صلاحية ولا نشاط
  const withTok = (t: string) => ({ Authorization: `Bearer ${t}` });
  let owner = ''; // جلسة المالك اللي بنشتغل بيها في التيستات

  const login = (username: string, password: string) =>
    request(h()).post('/auth/login').send({ username, password }).expect(201);

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    const db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await login('admin', 'admin1234');
    await request(h()).post('/auth/change-password').set(withTok(l.body.token)).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    owner = l.body.token; // الجلسة اللي غيّرت كلمة السر فضلت شغالة
  });
  afterAll(async () => { await app.close(); });

  it('changing the password keeps the session that changed it and ends the others', async () => {
    const other = await login('admin', 'newpass123');
    await request(h()).get(probe).set(withTok(other.body.token)).expect(200);

    const changed = await request(h()).post('/auth/change-password').set(withTok(owner))
      .send({ oldPassword: 'newpass123', newPassword: 'newpass456' }).expect(201);
    expect(changed.body.ok).toBe(true);

    await request(h()).get(probe).set(withTok(owner)).expect(200); // اللي غيّرها لسه شغال
    await request(h()).get(probe).set(withTok(other.body.token)).expect(401); // والتانية اتقفلت

    // نرجّع كلمة السر زي ما كانت لباقي التيستات
    await request(h()).post('/auth/change-password').set(withTok(owner))
      .send({ oldPassword: 'newpass456', newPassword: 'newpass123' }).expect(201);
  });

  it('signing out ends every session of that user, on the server', async () => {
    const l = await login('admin', 'newpass123');
    await request(h()).get(probe).set(withTok(l.body.token)).expect(200);
    await request(h()).post('/auth/logout').set(withTok(l.body.token)).expect(201);
    await request(h()).get(probe).set(withTok(l.body.token)).expect(401);
    await request(h()).get(probe).set(withTok(owner)).expect(401); // الخروج بيقفل جلسات نفس المستخدم كلها

    owner = (await login('admin', 'newpass123')).body.token; // المالك دخل من جديد
  });

  it('the owner resetting a cashier password ends the cashier sessions only', async () => {
    const made = await request(h()).post('/users').set(withTok(owner))
      .send({ username: 'cash', password: 'cash123456', fullName: 'كاشير', role: 'CASHIER' }).expect(201);
    const cashId = made.body.id as number;

    const l1 = await login('cash', 'cash123456');
    await request(h()).post('/auth/change-password').set(withTok(l1.body.token))
      .send({ oldPassword: 'cash123456', newPassword: 'cash123456' }).expect(201);
    const cashTok = l1.body.token as string;
    await request(h()).get(probe).set(withTok(cashTok)).expect(200);

    await request(h()).put(`/users/${cashId}`).set(withTok(owner)).send({ password: 'cash987654' }).expect(200);

    await request(h()).get(probe).set(withTok(cashTok)).expect(401); // توكن الكاشير القديم خلص
    await request(h()).get(probe).set(withTok(owner)).expect(200); // والمالك مازال شغال
  });

  it('a cashier signing out does not end the owner session', async () => {
    const l = await login('cash', 'cash987654');
    await request(h()).post('/auth/change-password').set(withTok(l.body.token))
      .send({ oldPassword: 'cash987654', newPassword: 'cash123456' }).expect(201);
    const cashTok = l.body.token as string;

    await request(h()).post('/auth/logout').set(withTok(cashTok)).expect(201);
    await request(h()).get(probe).set(withTok(cashTok)).expect(401);
    await request(h()).get(probe).set(withTok(owner)).expect(200);
  });
});
