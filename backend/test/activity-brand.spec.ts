import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * اسم ولوجو المحل لكل قسم: «مروه للشنط» غير «مروه لايت للملابس».
 *
 * القواعد اللي البنود دي بتحرسها:
 * ١) كل قسم بيطبع اسمه ولوجوه هو، ومفيش قسم بيشوف براند قسم تاني.
 * ٢) الفاتورة بتاخد نسخة من البراند وقت الإصدار، ففاتورة قديمة بتفضل باسمها ولوجوها مهما
 *    اتغيّر القسم بعدها أو المستخدم فتح قسم تاني وقت الطباعة.
 * ٣) النسخة الاحتياطية والاسترجاع بيرجّعوا البراند زي ما هو.
 * ٤) الفواتير اللي اتطبع قبل الميزة (من غير نسخة) بترجع لاسم ولوجو المحل العامّين، ومفيش افتراض.
 */
describe('brand per activity: the invoice keeps the name and logo it was issued with', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '', a1 = 0, a2 = 0, itemId = 0;
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const at = (activity: number) => ({ ...auth(), 'x-activity': String(activity) });
  const PNG = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
  const PNG2 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "ActivityBrand","Installment","InstallmentPlan","AuditLog","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","LoyaltyReset","Shift","Item","Party","Counter","Setting","User","Activity" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    // نشاطين: الأول بيتعمل لوحده أول ما البرنامج يفتح، والتاني بنضيفه
    a1 = (await request(h).get('/activities').set(auth()).expect(200)).body.activities[0].id;
    a2 = (await request(h).post('/activities').set(auth()).send({ name: 'شنط' }).expect(201)).body.activity.id;
    itemId = (await request(h).post('/items').set(at(a1)).send({ name: 'حقيبة', barcode: '555', pricePiasters: 10000, costPiasters: 7000 }).expect(201)).body.id;
    await request(h).post('/stock/receive').set(at(a1)).send({ itemId, qty: 100 }).expect(201);
    await request(h).post('/shift/open').set(at(a1)).send({ floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('كل قسم بيحفظ اسمه ولوجوه، والفاتورة في القسم ده بتطبع براند قسمها', async () => {
    await request(h).put('/settings/branding').set(at(a1)).send({ activityId: a1, name: 'مروه لايت للملابس', logo: PNG }).expect(200);
    await request(h).put('/settings/branding').set(at(a2)).send({ activityId: a2, name: 'مروه للشنط', logo: PNG2 }).expect(200);

    const s1 = (await request(h).get('/settings').set(at(a1)).expect(200)).body;
    const s2 = (await request(h).get('/settings').set(at(a2)).expect(200)).body;
    expect(s1.brandName).toBe('مروه لايت للملابس');
    expect(s2.brandName).toBe('مروه للشنط');
    expect(s1.brandLogo).not.toBe(s2.brandLogo);
    expect(s1.brandSource).toBe('ACTIVITY');
    // اسم المحل العام ما اتغيّرش: البراند طبقة فوقه، مش بديل عنه
    expect(s1.shopName).toBe(s2.shopName);
  });

  it('الفاتورة بتاخد نسخة وقت الإصدار، وتفضل عليها بعد تغيير القسم وبعد فتح قسم تاني', async () => {
    const sale = (await request(h).post('/sales').set(at(a1)).send({ lines: [{ itemId, qty: 1 }], cashPiasters: 10000 }).expect(201)).body;

    // القسم غيّر اسمه ولوجوه بعد إصدار الفاتورة
    await request(h).put('/settings/branding').set(at(a1)).send({ activityId: a1, name: 'مروه للملابس الجديدة', logo: PNG2 }).expect(200);

    // الفاتورة نفسها لسه باسم ولوجو وقت الإصدار — حتى لو الطلب جاي والقسم التاني مفتوح
    const asIssued = (await request(h).get(`/sales/${sale.number}`).set(at(a1)).expect(200)).body;
    expect(asIssued.brand.name).toBe('مروه لايت للملابس');
    expect(asIssued.brand.logo).toBe(PNG);
    expect(asIssued.brand.source).toBe('INVOICE');

    // والقسم المفتوح بقى بيطبع البراند الجديد للفواتير الجديدة
    const s1 = (await request(h).get('/settings').set(at(a1)).expect(200)).body;
    expect(s1.brandName).toBe('مروه للملابس الجديدة');

    // ومفيش تسريب: فاتورة قسم مش بتظهر من قسم تاني
    const other = await request(h).get(`/sales/${sale.number}`).set(at(a2));
    expect(other.body?.number).toBeUndefined();
    expect(other.body?.brand).toBeUndefined();
  });

  it('فاتورة قديمة من غير نسخة براند بترجع لاسم ولوجو المحل العامّين، ومفيش افتراض', async () => {
    await request(h).put('/settings/logo').set(at(a1)).send({ data: PNG }).expect(200);
    await request(h).put('/settings').set(at(a1)).send({ shopName: 'مروه' }).expect(200);
    const sale = (await request(h).post('/sales').set(at(a1)).send({ lines: [{ itemId, qty: 1 }], cashPiasters: 10000 }).expect(201)).body;
    // نحاكي فاتورة اتحفظت قبل الميزة: مفيش brandId
    await db.sale.updateMany({ where: { number: sale.number }, data: { brandId: null } });
    const old = (await request(h).get(`/sales/${sale.number}`).set(at(a1)).expect(200)).body;
    expect(old.brand.name).toBe('مروه');
    expect(old.brand.logo).toBe(PNG);
    expect(old.brand.source).toBe('SHOP');
  });

  it('النسخ الاحتياطي والاسترجاع بيرجّعوا البراند زي ما هو', async () => {
    await request(h).post('/shift/close').set(at(a1)).send({ countedPiasters: 0 }).expect(201);
    const made = (await request(h).post('/backup/now').set(auth()).expect(201)).body;
    await request(h).post('/backup/restore').set(auth()).send({ file: made.file }).expect(201);
    const s1 = (await request(h).get('/settings').set(at(a1)).expect(200)).body;
    const s2 = (await request(h).get('/settings').set(at(a2)).expect(200)).body;
    expect(s1.brandName).toBe('مروه للملابس الجديدة');
    expect(s2.brandName).toBe('مروه للشنط');
  });
});
