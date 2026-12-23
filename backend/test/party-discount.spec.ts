import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

describe('the customer standing discount (on the card, applied by phone at the till)', () => {
  let app: INestApplication, db: PrismaService, tok = '', itemId = 0;
  const h = () => app.getHttpServer();
  const A = () => ({ Authorization: `Bearer ${tok}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "AuditLog","Sale","PartyEntry","Party","StockMove","Shift","Item","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    itemId = (await request(h()).post('/items').set(A()).send({ name: 'صنف الخصم', pricePiasters: 10000 }).expect(201)).body.id;
    await request(h()).post('/stock/receive').set(A()).send({ itemId, qty: 50 }).expect(201);
    await request(h()).post('/shift/open').set(A()).send({ floatPiasters: 0 }).expect(201);
    await request(h()).put('/settings').set(A()).send({ maxDiscountPct: '10' }).expect(200);
  });
  afterAll(async () => { await app.close(); });

  it('is stored on the card, validated 0-100, editable, and suppliers never have one', async () => {
    const c = await request(h()).post('/parties').set(A()).send({ name: 'عميل خصم', phone: '01098765432', discountPct: 20 }).expect(201);
    expect(c.body.discountPct).toBe(20);
    for (const bad of [-1, 101, 2.5, 'كبير']) {
      const r = await request(h()).post('/parties').set(A()).send({ name: `عميل غلط ${bad}`, discountPct: bad as any });
      expect(r.status).toBe(400); expect(r.body.fix).toContain('من 0 لـ 100');
    }
    const s = await request(h()).post('/parties').set(A()).send({ name: 'مورد خصم', kind: 'SUPPLIER', discountPct: 50 }).expect(201);
    expect(s.body.discountPct).toBe(0);
    // edit: new percent, then phone; a duplicate phone is still refused while editing
    await request(h()).patch(`/parties/${c.body.id}`).set(A()).send({ discountPct: 15 }).expect(200);
    expect((await request(h()).patch(`/parties/${c.body.id}`).set(A()).send({ phone: '01055544433' }).expect(200)).body.phone).toBe('01055544433');
    await request(h()).post('/parties').set(A()).send({ name: 'عميل تاني', phone: '01011122233' }).expect(201);
    const dup = await request(h()).patch(`/parties/${c.body.id}`).set(A()).send({ phone: '01011122233' });
    expect(dup.status).toBe(409); expect(dup.body.what).toContain('عميل تاني');
    const noChange = await request(h()).patch(`/parties/${c.body.id}`).set(A()).send({});
    expect(noChange.status).toBe(400); expect(noChange.body.fix).toContain('غيّر');
    // the list carries it for the customers screen, and the till summary exposes it by phone
    const list = (await request(h()).get('/parties?kind=CUSTOMER').set(A()).expect(200)).body;
    expect(list.find((x: any) => x.name === 'عميل خصم').discountPct).toBe(15);
    const sum = (await request(h()).get('/loyalty/phone/01055544433').set(A()).expect(200)).body;
    expect(sum).toMatchObject({ name: 'عميل خصم', discountPct: 15 });
  });

  it('applies by phone above the cashier cap without a «خصم فوق الحد» log; anything beyond it follows the usual rules', async () => {
    // a cashier capped at 10%: the owner-set 15% card discount still goes through, because the owner pre-approved it
    await request(h()).post('/users').set(A()).send({ username: 'cashier-disc', password: 'cash123456', fullName: 'كاشير الخصم', role: 'CASHIER', perms: ['sell'] }).expect(201);
    const cl = await request(h()).post('/auth/login').send({ username: 'cashier-disc', password: 'cash123456' }).expect(201);
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${cl.body.token}` }).send({ oldPassword: 'cash123456', newPassword: 'cashier123' }).expect(201);
    const C = () => ({ Authorization: `Bearer ${cl.body.token}` });
    await request(h()).post('/shift/open').set(C()).send({ floatPiasters: 0 }).expect(201);
    const ok = await request(h()).post('/sales').set(C())
      .send({ lines: [{ itemId, qty: 1 }], loyaltyPhone: '01055544433', discountPiasters: 1500, cashPiasters: 8500 }).expect(201);
    expect(ok.body.discountPiasters).toBe(1500); expect(ok.body.totalPiasters).toBe(8500); expect(ok.body.partyId).not.toBeNull();
    // a different discount with the same phone is a manual one: the cap applies
    const manual = await request(h()).post('/sales').set(C())
      .send({ lines: [{ itemId, qty: 1 }], loyaltyPhone: '01055544433', discountPiasters: 1600, cashPiasters: 8400 });
    expect(manual.status).toBe(403); expect(manual.body.what).toContain('10%');
    // the same amount without the phone is refused too
    const noPhone = await request(h()).post('/sales').set(C())
      .send({ lines: [{ itemId, qty: 1 }], discountPiasters: 1500, cashPiasters: 8500 });
    expect(noPhone.status).toBe(403);
    // a line discount on top turns the card discount back into a capped one
    const stacked = await request(h()).post('/sales').set(C())
      .send({ lines: [{ itemId, qty: 1, lineDiscountPiasters: 100 }], loyaltyPhone: '01055544433', discountPiasters: 1485, cashPiasters: 100 });
    expect(stacked.status).toBe(403);
    // and the card discount never lands in «سجل العمليات» as an over-cap event
    const over = await db.auditLog.count({ where: { action: 'discount_over' } });
    expect(over).toBe(0);
  });

  it('a card discount inside the cap behaves like any sale, and a rounded percent is exact', async () => {
    await request(h()).post('/parties').set(A()).send({ name: 'عميل خمسة', phone: '01066677788', discountPct: 5 }).expect(201);
    // 5% on 100.00 = 5.00 exactly
    const r = await request(h()).post('/sales').set(A())
      .send({ lines: [{ itemId, qty: 1 }], loyaltyPhone: '01066677788', discountPiasters: 500, cashPiasters: 9500 }).expect(201);
    expect(r.body.totalPiasters).toBe(9500);
    // a mismatched amount (not the card's own discount) is still fine when inside the cap
    const within = await request(h()).post('/sales').set(A())
      .send({ lines: [{ itemId, qty: 1 }], loyaltyPhone: '01066677788', discountPiasters: 400, cashPiasters: 9600 }).expect(201);
    expect(within.body.totalPiasters).toBe(9600);
  });
});
