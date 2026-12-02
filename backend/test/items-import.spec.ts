import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { parseCsv, parseMoneyCell, readImportRows, toCsv } from '../src/items/items-import';

describe('items import and export', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '';
  const auth = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "PurchaseReturnLine","PurchaseReturn","PurchaseLine","Purchase","StockMove","SaleReturnLine","SaleReturn","SaleLine","Sale","PartyEntry","Shift","ItemUnit","ItemImage","Item","Category","Counter","Setting","User","StockAlert" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
  });
  afterAll(async () => { await app.close(); });

  it('reads a semicolon file with a BOM, Arabic digits and a decimal comma', () => {
    const csv = '\uFEFFالاسم;الباركود;التصنيف;سعر البيع;التكلفة;الرصيد;حد الطلب;الوحدة;المكان\r\nشاي;1001;بقالة;٢٥٫٥٠;20;12;5;قطعة;رف 1\r\nسكر;1002;;40;30;;;كيلو;\r\n';
    const rows = readImportRows(parseCsv(csv));
    expect(rows.length).toBe(2);
    expect(rows[0].name).toBe('شاي');
    expect(rows[0].pricePiasters).toBe(2550);
    expect(rows[0].stock).toBe(12);
    expect(rows[0].category).toBe('بقالة');
    expect(rows[1].unitType).toBe('WEIGHT');
    expect(rows[1].stock).toBeNull();
    expect(rows[0].error).toBeUndefined();
  });

  it('marks the bad rows with the Arabic fix instead of failing the whole file', () => {
    const csv = 'الاسم,الباركود,التصنيف,سعر البيع,التكلفة,الرصيد,حد الطلب,الوحدة,المكان\nشاي,1,,25.50,20,5,0,قطعة,\n,,,10,,,,\nسكر,1,,abc,,,,\n';
    const rows = readImportRows(parseCsv(csv));
    expect(rows[0].error).toBeUndefined();
    expect(rows[1].error).toContain('الاسم فاضي');
    expect(rows[2].error).toContain('سعر البيع مش رقم');
    const dup = readImportRows(parseCsv('الاسم,الباركود,التصنيف,سعر البيع,التكلفة,الرصيد,حد الطلب,الوحدة,المكان\nأ,9,,10,,,,\nب,9,,10,,,,\n'));
    expect(dup[1].error).toContain('مكرر');
  });

  it('preview says new / update / error and saves nothing, then commit creates with an opening stock movement', async () => {
    await request(h).post('/items').set(auth()).send({ name: 'شاي', barcode: '1', pricePiasters: 2000, costPiasters: 1500 }).expect(201);
    const csv = 'الاسم,الباركود,التصنيف,سعر البيع,التكلفة,الرصيد,حد الطلب,الوحدة,المكان\n'
      + 'شاي,1,بقالة,25.50,20,12,5,قطعة,رف 1\nسكر,2,بقالة,40.00,30,7,3,قطعة,رف 2\nمكرونة,3,,خطأ,10,,,,\n';
    const pv = await request(h).post('/items/import/preview').set(auth()).send({ csv }).expect(201);
    expect(pv.body.summary).toEqual({ total: 3, new: 1, update: 1, error: 1 });
    expect(pv.body.rows.find((r: any) => r.name === 'شاي').status).toBe('UPDATE');
    expect(pv.body.rows.find((r: any) => r.name === 'سكر').status).toBe('NEW');
    expect(pv.body.rows.find((r: any) => r.name === 'مكرونة').status).toBe('ERROR');
    expect(await db.item.count()).toBe(1); // nothing saved by the preview
    const done = await request(h).post('/items/import/commit').set(auth()).send({ csv }).expect(201);
    expect(done.body).toMatchObject({ created: 1, updated: 1, skipped: 1 });
    const sugar = (await db.item.findFirst({ where: { name: 'سكر' } }))!;
    expect(sugar.stock).toBe(7);
    expect(sugar.pricePiasters).toBe(4000);
    expect(sugar.costPiasters).toBe(3000);
    const tea = (await db.item.findFirst({ where: { name: 'شاي' } }))!;
    expect(tea.stock).toBe(12);
    const move = (await db.stockMove.findFirst({ where: { itemId: tea.id }, orderBy: { id: 'desc' } }))!;
    expect(move.note).toBe('تعديل من استيراد'); // an existing item's stock is corrected, not received again
    expect(move.type).toBe('ADJUST');
    const sugarMove = (await db.stockMove.findFirst({ where: { itemId: sugar.id } }))!;
    expect(sugarMove.note).toBe('رصيد أول المدة');
    expect(sugarMove.type).toBe('RECEIVE');
  });

  it('export writes the same columns the import reads, and hides cost from a user who may not see it', async () => {
    const ex = await request(h).get('/items/export').set(auth()).expect(200);
    const rows = parseCsv(ex.body.csv);
    expect(rows[0]).toEqual(['الاسم', 'الباركود', 'التصنيف', 'سعر البيع', 'التكلفة', 'الرصيد', 'حد الطلب', 'الوحدة', 'المكان']);
    expect(rows.find(r => r[0] === 'سكر')![3]).toBe('40.00');
    await request(h).post('/users').set(auth()).send({ username: 'store', password: 'store12345', fullName: 'أمين', role: 'CASHIER', perms: ['items_edit'] }).expect(201);
    await db.user.update({ where: { username: 'store' }, data: { mustChangePassword: false } });
    const t2 = (await request(h).post('/auth/login').send({ username: 'store', password: 'store12345' })).body.token;
    const ex2 = await request(h).get('/items/export').set({ Authorization: `Bearer ${t2}` }).expect(200);
    expect(parseCsv(ex2.body.csv)[0]).not.toContain('التكلفة');
  });

  it('the items list pages instead of stopping at a fixed cap', async () => {
    const many = 'الاسم,الباركود,التصنيف,سعر البيع,التكلفة,الرصيد,حد الطلب,الوحدة,المكان\n'
      + Array.from({ length: 60 }, (_, i) => `صنف ${i + 1},${5000 + i},,10.00,,,,\n`).join('');
    await request(h).post('/items/import/commit').set(auth()).send({ csv: many }).expect(201);
    const page1 = await request(h).get('/items?limit=50').set(auth()).expect(200);
    expect(page1.body.length).toBe(50);
    const page2 = await request(h).get('/items?limit=50&offset=50').set(auth()).expect(200);
    expect(page2.body.length).toBeGreaterThan(0);
    expect(page2.body[0].id).not.toBe(page1.body[0].id);
  });
});
