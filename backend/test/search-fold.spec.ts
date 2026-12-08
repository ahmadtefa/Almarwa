import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { searchKey } from '../src/common/search';

/** The cashier types what he hears. أ/إ/آ/ا, ى/ي, ة/ه, tashkeel and Arabic-Indic digits are one thing in a name search. A barcode stays exact. */
describe('name search folds the Arabic spellings', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  const post = (url: string, body: any = {}) => request(h).post(url).set(auth()).send(body);
  const names = async (q: string) => ((await request(h).get(`/items?q=${encodeURIComponent(q)}`).set(auth()).expect(200)).body as any[]).map(i => i.name);

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "Item","Party","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    for (const [name, barcode] of [['أرز مصري 1 كجم', '6221'], ['مكرونة إسباجتي 400 جم', '6222'], ['شاي العروسة 100 جم', '6223'], ['عصير مانجو', '6224'], ['صابون %50 _x', '6225']])
      await post('/items', { name, barcode, pricePiasters: 1000, costPiasters: 700 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('searchKey folds hamza, ya, ta marbuta, tashkeel, tatweel, digits, case and spaces', () => {
    expect(searchKey('  أَرُزّ ')).toBe('ارز');
    expect(searchKey('إسباجتي')).toBe('اسباجتي');
    expect(searchKey('مكرونة')).toBe('مكرونه');
    expect(searchKey('عصيـر مانجى')).toBe('عصير مانجي');
    expect(searchKey('٤٠٠ جم')).toBe('400 جم');
    expect(searchKey('ABC   def')).toBe('abc def');
  });

  it('a name typed without the hamza or with another spelling still finds the item', async () => {
    expect(await names('ارز')).toEqual(['أرز مصري 1 كجم']);
    expect(await names('أرز')).toEqual(['أرز مصري 1 كجم']);
    expect(await names('اسباجتي')).toEqual(['مكرونة إسباجتي 400 جم']);
    expect(await names('مكرونه')).toEqual(['مكرونة إسباجتي 400 جم']);
    expect(await names('العروسه')).toEqual(['شاي العروسة 100 جم']);
    expect(await names('مانجي')).toEqual([]); // ى→ي folds to «مانجي», which is not «مانجو»
  });

  it('Arabic-Indic digits in a name search match the Latin digits stored in the name', async () => {
    expect(await names('٤٠٠')).toEqual(['مكرونة إسباجتي 400 جم']);
    expect(await names('١٠٠ جم')).toEqual(['شاي العروسة 100 جم']);
  });

  it('a part of a name is found from anywhere, and % and _ are plain characters', async () => {
    expect(await names('روسة')).toEqual(['شاي العروسة 100 جم']);
    expect(await names('%50')).toEqual(['صابون %50 _x']);
    expect(await names('_x')).toEqual(['صابون %50 _x']);
    expect(await names('%')).toEqual(['صابون %50 _x']);
  });

  it('a barcode is still an exact match: a part of it finds nothing, the whole code (even in Arabic digits) finds the item', async () => {
    expect(await names('622')).toEqual([]);
    expect(await names('6221')).toEqual(['أرز مصري 1 كجم']);
    expect(await names('٦٢٢١')).toEqual(['أرز مصري 1 كجم']);
  });

  it('no match gives an empty list, and an empty search gives everything', async () => {
    expect(await names('مفيش')).toEqual([]);
    expect((await request(h).get('/items').set(auth()).expect(200)).body).toHaveLength(5);
  });

  it('the customers list uses the same folding', async () => {
    await post('/parties', { name: 'أحمد مصطفى', kind: 'CUSTOMER' }).expect(201);
    await post('/parties', { name: 'شركة النيل', kind: 'SUPPLIER' }).expect(201);
    const r = (await request(h).get('/parties?q=' + encodeURIComponent('احمد')).set(auth()).expect(200)).body;
    expect(r.map((x: any) => x.name)).toEqual(['أحمد مصطفى']);
  });
});
