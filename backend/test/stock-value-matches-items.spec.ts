import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * «قيمة المخزون» في قايمة الأصناف = التكلفة × الرصيد لكل صنف، ومجموعها لازم يساوي إجمالي
 * تقرير قيمة المخزون بالظبط — نفس المعادلة، والوزن بالجرام ÷ ١٠٠٠.
 */
describe('stock value: the list column adds up to the report', () => {
  let app: INestApplication, db: PrismaService, h: any, tok = '';
  const au = () => ({ Authorization: `Bearer ${tok}`, 'x-activity': '1' });
  const valueOf = (i: any) => {
    const cost = Number(i.costPiasters ?? 0), stock = Number(i.stock ?? 0);
    if (cost <= 0 || stock <= 0) return 0;
    return i.unitType === 'WEIGHT' ? Math.round((stock * cost) / 1000) : stock * cost;
  };

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "AuditLog","SaleLine","Sale","Shift","Item","Party","PartyEntry","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    tok = l.body.token;
    if (l.body.mustChangePassword) {
      await request(h).post('/auth/change-password').set(au()).send({ oldPassword: 'admin1234', newPassword: 'Almarwa-2026-x' }).expect(201);
      tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'Almarwa-2026-x' })).body.token;
    }
    // بالقطعة، بالوزن، وصنف مخزونه صفر — التلاتة لازم يتعاملوا صح
    const piece = (await request(h).post('/items').set(au()).send({ name: 'زيت', barcode: '7701', pricePiasters: 6000, costPiasters: 4500 }).expect(201)).body.id;
    const weight = (await request(h).post('/items').set(au()).send({ name: 'أرز', barcode: '7702', pricePiasters: 7800, costPiasters: 3900, unitType: 'WEIGHT' }).expect(201)).body.id;
    const empty = (await request(h).post('/items').set(au()).send({ name: 'سكر', barcode: '7703', pricePiasters: 3500, costPiasters: 2600 }).expect(201)).body.id;
    await request(h).post('/stock/receive').set(au()).send({ itemId: piece, qty: 24 }).expect(201);
    await request(h).post('/stock/receive').set(au()).send({ itemId: weight, qty: 5000 }).expect(201);
    expect(empty).toBeGreaterThan(0);
  });
  afterAll(async () => { await app.close(); });

  it('the column sums to the report total', async () => {
    const items = (await request(h).get('/items').set(au()).expect(200)).body as any[];
    const sum = items.reduce((a, i) => a + valueOf(i), 0);
    const report = (await request(h).get('/reports/stock-value').set(au()).expect(200)).body.stockValueAtCostPiasters as number;
    expect(sum).toBe(report);
    // الأرقام نفسها: ٢٤ × ٤٥٫٠٠ + ٥ كجم × ٣٩٫٠٠ = ١٠٨٠٫٠٠ + ١٩٥٫٠٠ = ١٢٧٥٫٠٠
    expect(report).toBe(108000 + 19500);
  });
});
