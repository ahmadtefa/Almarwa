import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { costPrefixes } from '../src/common/pricing';

/**
 * أداة إصلاح أسعار الجملة المحسوبة تلقائياً: شاشة الصنف كانت بتحسب سعر الجملة من التكلفة × النسبة
 * وتكتبه في الخانة، وأول رقم في التكلفة كان بيثبّته (500 بتتكتب 5 ثم 0 ثم 0، فيقف عند 5.75).
 * الأداة بتلاقي الحالتين، بتعرض القديم والصح، وبتنفّذ بس بـapply صريح.
 */
describe('auto wholesale prices: review and repair', () => {
  let app: INestApplication, db: PrismaService, h: any;
  let owner = '';
  const A = (t: string) => ({ Authorization: `Bearer ${t}` });

  const newItem = async (body: any) => (await request(h).post('/items').set(A(owner)).send(body).expect(201)).body;
  const item = async (id: number) => (await request(h).get('/items?limit=500').set(A(owner)).expect(200)).body.find((i: any) => i.id === id);

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "AuditLog","ItemPriceLog","SaleLine","Sale","Shift","Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    let token = l.body.token;
    if (l.body.mustChangePassword) {
      await request(h).post('/auth/change-password').set(A(token)).send({ oldPassword: 'admin1234', newPassword: 'admin1234x' }).expect(201);
      token = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234x' })).body.token;
    }
    owner = token;
    await db.setting.createMany({ data: [{ key: 'marginSalePct', value: '25' }, { key: 'marginWholesalePct', value: '15' }], skipDuplicates: true });
  });
  afterAll(async () => { await app.close(); });

  it('أول أجزاء التكلفة: 500 جنيه → 5 و50 (والقيمة الكاملة مش جزء)', () => {
    expect(costPrefixes(50000)).toEqual([500, 5000]);
    expect(costPrefixes(500)).toEqual([]);
    expect(costPrefixes(133)).toEqual([100, 130]);
    expect(costPrefixes(0)).toEqual([]);
  });

  it('بيرصد الحالتين: 575 (اتحسبت من أول رقم) و11500 (اتحسبت صح)، وسايب اللي مكتوب بإيد', async () => {
    const frozen = await newItem({ name: 'جزمه', costPiasters: 50000, pricePiasters: 62500, wholesalePricePiasters: 575 });
    const full = await newItem({ name: 'شاي', costPiasters: 10000, pricePiasters: 12500, wholesalePricePiasters: 11500 });
    const manual = await newItem({ name: 'شنطة', costPiasters: 10000, pricePiasters: 12500, wholesalePricePiasters: 9000 });

    const r = await request(h).post('/items/wholesale-auto').set(A(owner)).send({}).expect(201);
    expect(r.body.applied).toBe(false);
    const ids = r.body.items.map((i: any) => i.id);
    expect(ids).toContain(frozen.id);
    expect(ids).toContain(full.id);
    expect(ids).not.toContain(manual.id);
    const row = r.body.items.find((i: any) => i.id === frozen.id);
    expect(row.wholesalePiasters).toBe(575); // المتخزن الغلط
    expect(row.suggestedPiasters).toBe(57500); // التكلفة × 15%
    expect(row.from).toBe('partial');
    // المراجعة مش بتغيّر حاجة
    expect((await item(frozen.id)).wholesalePricePiasters).toBe(575);
  });

  it('«اكتب السعر الصح»: بيحوّل 575 لـ57500 وبيسجّل في سجل العمليات', async () => {
    const before = await request(h).post('/items/wholesale-auto').set(A(owner)).send({}).expect(201);
    expect(before.body.count).toBeGreaterThan(0);
    const r = await request(h).post('/items/wholesale-auto').set(A(owner)).send({ apply: 'fix' }).expect(201);
    expect(r.body.applied).toBe(true);
    expect(r.body.changed).toBe(before.body.count);
    const rows = (await request(h).get('/items?limit=500').set(A(owner)).expect(200)).body;
    const jazzma = rows.find((i: any) => i.name === 'جزمه');
    expect(jazzma.wholesalePricePiasters).toBe(57500); // 500 × 1.15
    const shai = rows.find((i: any) => i.name === 'شاي');
    expect(shai.wholesalePricePiasters).toBe(11500); // ما اتغيّرش (كان صح)
    const manual = rows.find((i: any) => i.name === 'شنطة');
    expect(manual.wholesalePricePiasters).toBe(9000); // مكتوب بإيد: ما اتلمسش
    const logs = await db.$queryRawUnsafe<any[]>('SELECT "action","detail" FROM "AuditLog" ORDER BY id DESC LIMIT 5');
    expect(logs.some(l => `${l.detail}`.includes('كتب سعر الجملة الصح'))).toBe(true);
  });

  it('«امسح» بيرجّع السعر صفر، وصفر = مفيش سعر جملة (البيع بالجملة يرجع للقطاعي)', async () => {
    await newItem({ name: 'كيس', costPiasters: 2000, pricePiasters: 2500, wholesalePricePiasters: 2300 });
    const r = await request(h).post('/items/wholesale-auto').set(A(owner)).send({ apply: 'clear' }).expect(201);
    expect(r.body.applied).toBe(true);
    const rows = (await request(h).get('/items?limit=500').set(A(owner)).expect(200)).body;
    expect(rows.find((i: any) => i.name === 'كيس').wholesalePricePiasters).toBe(0);
    const logs = await db.$queryRawUnsafe<any[]>('SELECT "detail" FROM "AuditLog" ORDER BY id DESC LIMIT 5');
    expect(logs.some(l => `${l.detail}`.includes('مسح سعر الجملة المحسوب'))).toBe(true);
    // مفيش حاجة باقية تتصلح
    const after = await request(h).post('/items/wholesale-auto').set(A(owner)).send({}).expect(201);
    expect(after.body.count).toBe(0);
  });

  it('صنف تكلفته صفر أو من غير سعر جملة مش بيظهر في القايمة', async () => {
    await newItem({ name: 'بونبون', costPiasters: 0, pricePiasters: 100, wholesalePricePiasters: 0 });
    await newItem({ name: 'لبان', costPiasters: 5000, pricePiasters: 6000, wholesalePricePiasters: 0 });
    const r = await request(h).post('/items/wholesale-auto').set(A(owner)).send({}).expect(201);
    expect(r.body.items.some((i: any) => i.name === 'بونبون' || i.name === 'لبان')).toBe(false);
  });
});
