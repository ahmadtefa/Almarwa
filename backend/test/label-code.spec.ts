import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { labelCode, firstDigitsFor } from '../src/items/label-code';
import { parseScale, SCALE_DEFAULTS, scaleCfg } from '../src/common/scale';

/**
 * الملصق المطبوع: الصنف اللي ليه باركود بيفضل بباركوده (الملصقات القديمة شغالة زي ما هي)، والصنف اللي ملوش
 * باركود بياخد كود قصير بطول الإعداد، ومايبدأش أبداً برقم بادئة الميزان عشان مايتقريش كملصق ميزان.
 */
describe('the printed label code', () => {
  let app: INestApplication, tok = '', db: PrismaService;
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}` });
  const make = (body: any) => request(h()).post('/items').set(A()).send(body).expect(201);
  const labelCodeOf = (id: number) => request(h()).post(`/items/${id}/label-code`).set(A());
  const get = (code: string) => request(h()).get(`/items/barcode/${encodeURIComponent(code)}`).set(A());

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

  it('the generator keeps the wanted length, never starts with the scale prefix, and skips taken codes', async () => {
    expect(firstDigitsFor('2')).not.toContain('2');
    // مفيش كود بيبدأ ببادئة الميزان، ولا مرة، على أي طول من التلاتة
    for (const len of [6, 8, 13]) {
      for (let i = 0; i < 40; i++) {
        const c = await labelCode(len, '2', async () => false);
        expect(c).not.toBeNull();
        expect(c!.length).toBe(len);
        expect(c!.startsWith('2')).toBe(false);
        expect(parseScale(c!, scaleCfg({}))).toBeNull(); // ولا واحد منهم بيتقري كملصق ميزان
      }
    }
    // الكود المأخوذ بيتخطى واللي بعده بيتاخد
    const seen: string[] = [];
    const taken = async (c: string) => { seen.push(c); return seen.length === 1; };
    let n = 0; const rand = (max: number) => (n++ % max); // مولد أرقام ثابت عشان الاختبار
    const picked = await labelCode(6, '2', taken, rand);
    expect(seen.length).toBe(2);
    expect(picked).not.toBe(seen[0]);
    // طول مش من التلاتة = مفيش كود
    expect(await labelCode(7, '2', async () => false)).toBeNull();
  });

  it('a new item gets a 6-digit label code by default, saved on the item and readable at the till', async () => {
    const it = await make({ name: 'شاي العروسة', pricePiasters: 4500 });
    const r = await labelCodeOf(it.body.id).expect(201);
    expect(r.body.created).toBe(true);
    expect(r.body.barcode).toMatch(/^[0-9]{6}$/);
    expect(r.body.barcode.startsWith('2')).toBe(false);
    // محفوظ على الصنف، والكاشير بيلاقيه
    expect((await db.item.findUnique({ where: { id: it.body.id } }))!.barcode).toBe(r.body.barcode);
    const scan = await get(r.body.barcode).expect(200);
    expect(scan.body.id).toBe(it.body.id);
    // تاني مرة بيرجّع نفس الكود بدل ما يولّد جديد
    const again = await labelCodeOf(it.body.id).expect(201);
    expect(again.body).toMatchObject({ barcode: r.body.barcode, created: false });
  });

  it('the shop chooses 6, 8 or 13 digits; anything else is refused with the fix', async () => {
    const eight = await make({ name: 'سكر ناعم', pricePiasters: 3000 });
    await request(h()).put('/settings').set(A()).send({ labelCodeLen: '8' }).expect(200);
    const r8 = await labelCodeOf(eight.body.id).expect(201);
    expect(r8.body.barcode).toMatch(/^[0-9]{8}$/);
    const thirteen = await make({ name: 'زيت عافية', pricePiasters: 12000 });
    await request(h()).put('/settings').set(A()).send({ labelCodeLen: '13' }).expect(200);
    const r13 = await labelCodeOf(thirteen.body.id).expect(201);
    expect(r13.body.barcode).toMatch(/^[0-9]{13}$/);
    // 13 رقم مسموح، بس مايبدأش ببادئة الميزان عشان مايتقريش كملصق ميزان
    expect(r13.body.barcode.startsWith('2')).toBe(false);
    expect(parseScale(r13.body.barcode, scaleCfg(SCALE_DEFAULTS))).toBeNull();
    expect((await get(r13.body.barcode).expect(200)).body.id).toBe(thirteen.body.id);
    const bad = await request(h()).put('/settings').set(A()).send({ labelCodeLen: '14' });
    expect(bad.status).toBe(400);
    expect(bad.body.what).toContain('طول باركود الملصق');
    expect(bad.body.fix).toContain('13');
    await request(h()).put('/settings').set(A()).send({ labelCodeLen: '6' }).expect(200);
  });

  it('an item that already has a barcode keeps it: old 13- and 14-digit labels still scan', async () => {
    const old13 = await make({ name: 'جبنة قديمة', pricePiasters: 9000, barcode: '2000000000123' });
    const keep13 = await labelCodeOf(old13.body.id).expect(201);
    expect(keep13.body).toMatchObject({ barcode: '2000000000123', created: false });
    expect((await get('2000000000123').expect(200)).body.id).toBe(old13.body.id);

    const old14 = await make({ name: 'صنف بملصق 14 رقم', pricePiasters: 1500, barcode: '29000000000017' });
    const keep14 = await labelCodeOf(old14.body.id).expect(201);
    expect(keep14.body).toMatchObject({ barcode: '29000000000017', created: false });
    const scan = await get('29000000000017').expect(200);
    expect(scan.body.id).toBe(old14.body.id);
    expect(scan.body.scaleWeightGrams).toBeUndefined();
  });

  it('a label code never lands on a code a carton already carries', async () => {
    const it = await make({ name: 'مكرونة', pricePiasters: 2000 });
    // بناخد أول كود كان هيتولد، ونحطه على وحدة صنف تاني، ونتأكد إن التوليد بيتخطاه
    const first = await labelCode(6, '2', async () => false);
    const other = await make({ name: 'رز', pricePiasters: 3500 });
    await db.itemUnit.create({ data: { activityId: 1, itemId: other.body.id, name: 'كرتونة', factor: 12, pricePiasters: 40000, barcode: first } });
    let n = 0; // نفس مولّد الأرقام الثابت: بيتولّد نفس الكود كل مرة، فلازم يتخطى المأخوذ
    const taken = async (c: string) => !!(await db.itemUnit.findUnique({ where: { activityId_barcode: { activityId: 1, barcode: c } } }));
    const picked = await labelCode(6, '2', taken, (max: number) => (n++ % max));
    expect(picked).not.toBe(first);
    const r = await labelCodeOf(it.body.id).expect(201);
    expect(r.body.barcode).not.toBe(first);
    expect((await get(r.body.barcode).expect(200)).body.id).toBe(it.body.id);
  });
});
