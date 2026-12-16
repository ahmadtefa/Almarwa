import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { gramsForPrice, parseScale, scaleCfg } from '../src/common/scale';

describe('weighing-scale barcodes', () => {
  let app: INestApplication, tok = '';
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    const db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "Item","Category","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
  });
  afterAll(async () => { await app.close(); });

  it('reads the code and the weight out of a label (pure parsing, default format)', () => {
    const c = scaleCfg({});
    expect(parseScale('2000123012507', c)).toEqual({ scaleCode: '000123', weightGrams: 1250 });
    expect(parseScale('2000123000005', c)).toEqual({ scaleCode: '000123', weightGrams: 0 });
    expect(parseScale('6221001100011', c)).toBeNull(); // an ordinary barcode
    expect(parseScale('200123012500', c)).toBeNull(); // 12 digits
    // weight in 10 g units
    expect(parseScale('2000123012507', scaleCfg({ scaleDecimals: '2' }))!.weightGrams).toBe(12500);
  });

  it('a weighed item with a scale code is found by a label, with its weight; everything else is refused with the fix', async () => {
    const cheese = (await request(h()).post('/items').set(A()).send({ name: 'جبنة رومي', unitType: 'WEIGHT', pricePiasters: 30000, scaleCode: '000123' }).expect(201)).body;
    expect(cheese.scaleCode).toBe('000123');
    const r = await request(h()).get('/items/barcode/2000123012507').set(A()).expect(200);
    expect(r.body.id).toBe(cheese.id); expect(r.body.scaleWeightGrams).toBe(1250);
    // unknown scale code: no weighed item carries it, so the code is simply not registered — never another item
    const unk = await request(h()).get('/items/barcode/2999999012507').set(A());
    expect(unk.status).toBe(404); expect(unk.body.what).toContain('مش مسجل');
    // zero weight
    const zero = await request(h()).get('/items/barcode/2000123000005').set(A());
    expect(zero.status).toBe(409); expect(zero.body.what).toContain('صفر');
    // an ordinary barcode still goes the old way
    await request(h()).get('/items/barcode/6221001100011').set(A()).expect(404);
    // the settings test field says the same thing
    const t = await request(h()).get('/items/scale/test?code=2000123012507').set(A()).expect(200);
    expect(t.body).toMatchObject({ ok: true, scaleCode: '000123', weightGrams: 1250, item: { id: cheese.id } });
    expect((await request(h()).get('/items/scale/test?code=123').set(A()).expect(200)).body.ok).toBe(false);
  });

  it('price mode: the label carries money and the weight comes from the kilo price', async () => {
    // pure parsing: 60.00 pounds with 2 decimals
    const c = scaleCfg({ scaleMode: 'price', scaleDecimals: '2' });
    expect(parseScale('2000123060009', c)).toEqual({ scaleCode: '000123', pricePiasters: 6000 });
    expect(parseScale('2000123060009', scaleCfg({ scaleMode: 'price', scaleDecimals: '3' }))!.pricePiasters).toBe(600);
    // the weight: 60.00 at 300.00/kg = 200 g
    expect(gramsForPrice(6000, 30000)).toBe(200);
    expect(gramsForPrice(6000, 0)).toBe(0);
    // at the till (the cheese with scaleCode 000123 exists from the test above)
    await request(h()).put('/settings').set(A()).send({ scalePrefix: '2', scaleCodeLen: '6', scaleWeightLen: '5', scaleDecimals: '2', scaleMode: 'price' }).expect(200);
    try {
      const r = await request(h()).get('/items/barcode/2000123060009').set(A()).expect(200);
      expect(r.body.name).toBe('جبنة رومي'); expect(r.body.scaleWeightGrams).toBe(200);
      // a zero price on the label and a zero kilo price are both refused with the fix
      const zp = await request(h()).get('/items/barcode/2000123000009').set(A());
      expect(zp.status).toBe(409); expect(zp.body.what).toContain('سعره صفر');
      await request(h()).post('/items').set(A()).send({ name: 'صنف ببلاش', unitType: 'WEIGHT', pricePiasters: 0, scaleCode: '000555' }).expect(201);
      const zk = await request(h()).get('/items/barcode/2000555600009').set(A());
      expect(zk.status).toBe(409); expect(zk.body.fix).toContain('سعر الكيلو');
      // the settings probe shows the price and the computed weight
      const t = await request(h()).get('/items/scale/test?code=2000123060009').set(A()).expect(200);
      expect(t.body).toMatchObject({ ok: true, scaleCode: '000123', pricePiasters: 6000, weightGrams: 200, item: { name: 'جبنة رومي' } });
      // the mode value itself is validated
      const badMode = await request(h()).put('/settings').set(A()).send({ scaleMode: 'banana' });
      expect(badMode.status).toBe(400); expect(badMode.body.fix).toContain('وزن');
    } finally {
      await request(h()).put('/settings').set(A()).send({ scalePrefix: '2', scaleCodeLen: '6', scaleWeightLen: '5', scaleDecimals: '3', scaleMode: 'weight' }).expect(200);
    }
    // weight mode is back to the old behaviour
    expect((await request(h()).get('/items/barcode/2000123012507').set(A()).expect(200)).body.scaleWeightGrams).toBe(1250);
  });

  it('a real item whose own barcode starts with the prefix is still found by that barcode', async () => {
    // باركود 13 رقم بيبدأ ببادئة الميزان، ومفيش صنف موزون بالكود اللي جواه: بيتقري هو الأول، مش ملصق ميزان
    await request(h()).post('/items').set(A()).send({ name: 'صنف باركوده بيبدأ بـ 2', barcode: '2009999012507', pricePiasters: 500 }).expect(201);
    const r = await request(h()).get('/items/barcode/2009999012507').set(A()).expect(200);
    expect(r.body.name).toBe('صنف باركوده بيبدأ بـ 2'); expect(r.body.scaleWeightGrams).toBeUndefined();
    // ولو فيه صنف موزون فعلاً بنفس الكود، التعارض بيوقف الحفظ برسالة فيها اسمه — مش اختيار صامت
    const clash = await request(h()).post('/items').set(A()).send({ name: 'تاني', barcode: '2000123012507', pricePiasters: 500 });
    expect(clash.status).toBe(400); expect(clash.body.what).toContain('جبنة رومي');
  });

  it('refuses a wrong scale code with the fix', async () => {
    const dup = await request(h()).post('/items').set(A()).send({ name: 'لحمة', unitType: 'WEIGHT', pricePiasters: 30000, scaleCode: '000123' });
    expect(dup.status).toBe(400); expect(dup.body.what).toContain('جبنة رومي');
    const short = await request(h()).post('/items').set(A()).send({ name: 'لحمة', unitType: 'WEIGHT', pricePiasters: 30000, scaleCode: '12' });
    expect(short.status).toBe(400); expect(short.body.what).toContain('6');
    const piece = await request(h()).post('/items').set(A()).send({ name: 'قطعة', pricePiasters: 100, scaleCode: '000777' });
    expect(piece.status).toBe(400); expect(piece.body.what).toContain('الموزونة');
  });

  it('editing keeps or clears the code; the settings refuse a format that is not 13 digits', async () => {
    const it = (await request(h()).get('/items?q=جبنة').set(A()).expect(200)).body[0];
    await request(h()).put(`/items/${it.id}`).set(A()).send({ name: 'جبنة رومي', pricePiasters: 31000 }).expect(200);
    expect((await request(h()).get('/items/barcode/2000123020007').set(A())).body.id).toBe(it.id);
    await request(h()).put(`/items/${it.id}`).set(A()).send({ name: 'جبنة رومي', pricePiasters: 31000, scaleCode: '' }).expect(200);
    expect((await request(h()).get('/items/barcode/2000123020007').set(A())).status).not.toBe(200);
    const bad = await request(h()).put('/settings').set(A()).send({ scaleCodeLen: '7' });
    expect(bad.status).toBe(400); expect(bad.body.what).toContain('14'); expect(bad.body.fix).toContain('13');
    // a consistent change is saved: 4-digit code + 6-digit weight
    const ok = await request(h()).put('/settings').set(A()).send({ scalePrefix: '20', scaleCodeLen: '5', scaleWeightLen: '5' }).expect(200);
    expect(ok.body.scaleCodeLen).toBe('5');
  });
});
