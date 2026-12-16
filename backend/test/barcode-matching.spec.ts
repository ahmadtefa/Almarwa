import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { ensureScaleCodeIndex } from '../src/items/scale-code-index';

/**
 * أي كود بيتقرا في الكاشير: الكود المسجل على صنف أو وحدة بيتطابق بالحرف الأول، والتفسير كملصق ميزان مايحصلش
 * غير لما مفيش تطابق مسجل وفيه صنف موزون فعلاً بالكود اللي جوه الملصق. ولو الكود ليه قراءتين، الكاشير بيقف
 * ويقول اسم الصنفين بدل ما يختار واحد بصمت.
 */
describe('barcode matching at the till', () => {
  let app: INestApplication, tok = '', db: PrismaService;
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}` });
  const get = (code: string) => request(h()).get(`/items/barcode/${encodeURIComponent(code)}`).set(A());
  const make = (body: any) => request(h()).post('/items').set(A()).send(body).expect(201);

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "ItemUnit","Item","Category","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
  });
  afterAll(async () => { await app.close(); });

  it('a 13-digit barcode registered on an item is read as that item, exactly', async () => {
    const water = await make({ name: 'مياه معدنية', pricePiasters: 500, barcode: '2001234005001' });
    const r = await get('2001234005001');
    expect(r.status).toBe(200);
    expect(r.body.id).toBe(water.body.id);
    expect(r.body.viaScale).toBeUndefined();
    expect(r.body.scaleWeightGrams).toBeUndefined();
  });

  it('a real scale label still reads the weighed item, with its weight', async () => {
    const cheese = await make({ name: 'جبنة رومي', unitType: 'WEIGHT', pricePiasters: 30000, scaleCode: '009999' });
    const label = await get('2009999012507'); // بادئة 2 + كود 009999 + وزن 01250 + رقم تحقق
    expect(label.status).toBe(200);
    expect(label.body.id).toBe(cheese.body.id);
    expect(label.body.scaleWeightGrams).toBe(1250);
    expect(label.body.viaScale).toBe(true);
  });

  it('a 13-digit code that is not registered and matches no weighed item is "not registered", never another item', async () => {
    const r = await get('2007777005001'); // شكله ملصق ميزان بكود 007777، ومفيش صنف موزون بالكود ده
    expect(r.status).toBe(404);
    expect(r.body.what).toContain('مش مسجل');
    expect(r.body.id).toBeUndefined();
  });

  it('one code with two readings stops the till and names both items, instead of picking one silently', async () => {
    const meat = await make({ name: 'لحمة مفرومة', unitType: 'WEIGHT', pricePiasters: 40000, scaleCode: '005555' });
    // الحفظ نفسه بيرفض الباركود المتعارض ويقول اسم الصنف التاني
    const clash = await request(h()).post('/items').set(A()).send({ name: 'شيبسي', pricePiasters: 1000, barcode: '2005555005001' });
    expect(clash.status).toBe(400);
    expect(clash.body.what).toContain('ملصق ميزان');
    expect(clash.body.what).toContain('لحمة مفرومة');
    // بيانات قديمة فيها التعارض: القراءة بتقف برسالة فيها اسم الصنفين
    const chips = await make({ name: 'شيبسي', pricePiasters: 1000 });
    await db.item.update({ where: { id: chips.body.id }, data: { barcode: '2005555005001' } });
    const r = await get('2005555005001');
    expect(r.status).toBe(409);
    expect(r.body.what).toContain('شيبسي');
    expect(r.body.what).toContain('لحمة مفرومة');
    expect(r.body.id).toBeUndefined();
  });

  it('the same code on an item and on a unit: the item wins, because that is what is written on the product', async () => {
    const a = await make({ name: 'شاي', pricePiasters: 2500, barcode: '7001234567890' });
    const b = await make({ name: 'سكر', pricePiasters: 3000 });
    await request(h()).put(`/items/${b.body.id}/units`).set(A())
      .send({ units: [{ name: 'كرتونة', factor: 10, pricePiasters: 28000, barcode: '7001234567890' }] }).expect(400);
    // الحفظ بيرفض التكرار ده؛ بنكتبه في القاعدة مباشرة عشان نختبر القراءة على بيانات قديمة
    await db.itemUnit.create({ data: { activityId: 1, itemId: b.body.id, name: 'كرتونة', factor: 10, pricePiasters: 28000, barcode: '7001234567890' } });
    const r = await get('7001234567890');
    expect(r.status).toBe(200);
    expect(r.body.id).toBe(a.body.id);
    expect(r.body.sellUnit).toBeUndefined();
  });

  it('a 6-digit code that is not registered is "not registered" (the till then offers the one-step add)', async () => {
    const r = await get('123456');
    expect(r.status).toBe(404);
    expect(r.body.what).toContain('مش مسجل');
    expect(await db.item.count({ where: { barcode: '123456' } })).toBe(0);
  });

  it('a barcode is stored and read back trimmed, and Arabic-Indic digits mean the same digits', async () => {
    const it = await make({ name: 'لبن', pricePiasters: 1500, barcode: '  7001  ' });
    expect(it.body.barcode).toBe('7001');
    expect((await get('7001')).body.id).toBe(it.body.id);
    expect((await get(' 7001 ')).body.id).toBe(it.body.id);
    const ar = await make({ name: 'زبدة', pricePiasters: 4000, barcode: '12345' });
    const scanned = await get('١٢٣٤٥'); // نفس الكود بأرقام عربية على الكيبورد
    expect(scanned.status).toBe(200);
    expect(scanned.body.id).toBe(ar.body.id);
  });

  it('one weighed item per scale code: the database refuses a duplicate, and an install that already has one still opens', async () => {
    await db.$executeRawUnsafe('DROP INDEX IF EXISTS "Item_activity_scaleCode_unique"');
    const dupA = await db.item.create({ data: { activityId: 1, name: 'لحمة أ', unitType: 'WEIGHT', unit: 'كجم', pricePiasters: 100, barcode: '9000001', scaleCode: '006666' } });
    const dupB = await db.item.create({ data: { activityId: 1, name: 'لحمة ب', unitType: 'WEIGHT', unit: 'كجم', pricePiasters: 100, barcode: '9000002', scaleCode: '006666' } });
    const warned = await ensureScaleCodeIndex(db);
    expect(warned.created).toBe(false);
    expect(warned.duplicates).toContain('006666');

    await db.item.deleteMany({ where: { id: { in: [dupA.id, dupB.id] } } });
    const made = await ensureScaleCodeIndex(db);
    expect(made.created).toBe(true);

    const first = await make({ name: 'فراخ', unitType: 'WEIGHT', pricePiasters: 12000, scaleCode: '007777' });
    const second = await request(h()).post('/items').set(A()).send({ name: 'فراخ تانية', unitType: 'WEIGHT', pricePiasters: 12000, scaleCode: '007777' });
    expect(second.status).toBe(400);
    expect(second.body.what).toContain('مستخدم');
    expect((await get('2007777010003')).body.id).toBe(first.body.id);
  });
});
