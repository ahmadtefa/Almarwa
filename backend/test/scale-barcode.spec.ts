import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { parseScale, scaleCfg } from '../src/common/scale';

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
    // unknown scale code: a clear 409 (not the "register this barcode" path)
    const unk = await request(h()).get('/items/barcode/2999999012507').set(A());
    expect(unk.status).toBe(409); expect(unk.body.what).toContain('999999'); expect(unk.body.fix).toContain('كود الميزان');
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

  it('a real item whose own barcode starts with the prefix is still found by that barcode', async () => {
    await request(h()).post('/items').set(A()).send({ name: 'صنف باركوده بيبدأ بـ 2', barcode: '2000123012507', pricePiasters: 500 }).expect(201);
    const r = await request(h()).get('/items/barcode/2000123012507').set(A()).expect(200);
    expect(r.body.name).toBe('صنف باركوده بيبدأ بـ 2'); expect(r.body.scaleWeightGrams).toBeUndefined();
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
