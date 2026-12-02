import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { DrawerService, pulseScript, DRAWER_PULSE_HEX } from '../src/shifts/drawer.service';

describe('drawer pay-in / pay-out and the optional pulse', () => {
  let app: INestApplication, tok = '', cashier = '';
  const h = () => app.getHttpServer();
  const A = (t = tok) => ({ Authorization: `Bearer ${t}` });
  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    const db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "DrawerMove","Sale","Shift","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    await request(h()).post('/users').set(A()).send({ username: 'cash1', fullName: 'كاشير', password: 'cashier123', role: 'CASHIER' }).expect(201);
    await db.user.updateMany({ data: { mustChangePassword: false } });
    cashier = (await request(h()).post('/auth/login').send({ username: 'cash1', password: 'cashier123' })).body.token;
  });
  afterAll(async () => { await app.close(); });

  it('needs an open shift, a reason and a sane amount; each refusal says the fix', async () => {
    const r = await request(h()).post('/shift/drawer').set(A()).send({ kind: 'IN', amountPiasters: 5000, reason: 'فكة' }).expect(400);
    expect(r.body.message).toMatch(/افتح وردية/);
    await request(h()).post('/shift/open').set(A()).send({ floatPiasters: 10000 }).expect(201);
    expect((await request(h()).post('/shift/drawer').set(A()).send({ kind: 'IN', amountPiasters: 5000, reason: '' }).expect(400)).body.message).toMatch(/السبب/);
    expect((await request(h()).post('/shift/drawer').set(A()).send({ kind: 'IN', amountPiasters: 0, reason: 'فكة' }).expect(400)).body.message).toMatch(/المبلغ/);
    expect((await request(h()).post('/shift/drawer').set(A()).send({ kind: 'X', amountPiasters: 100, reason: 'فكة' }).expect(400)).body.message).toMatch(/نوع/);
  });

  it('counts in the expected cash: float + in - out; taking out more than the drawer holds is refused', async () => {
    await request(h()).post('/shift/drawer').set(A()).send({ kind: 'IN', amountPiasters: 5000, reason: 'فكة من البنك' }).expect(201);
    await request(h()).post('/shift/drawer').set(A()).send({ kind: 'OUT', amountPiasters: 3000, reason: 'سلفة' }).expect(201);
    const s = (await request(h()).get('/shift/summary').set(A()).expect(200)).body;
    expect(s.drawerInPiasters).toBe(5000); expect(s.drawerOutPiasters).toBe(3000);
    expect(s.expectedPiasters).toBe(10000 + 5000 - 3000);
    const big = await request(h()).post('/shift/drawer').set(A()).send({ kind: 'OUT', amountPiasters: 12001, reason: 'كتير' }).expect(409);
    expect(big.body.message).toMatch(/120\.00/);
    expect((await request(h()).get('/shift/drawer').set(A()).expect(200)).body).toHaveLength(2);
    // closing: the expected figure the shift is closed against includes the moves
    const c = (await request(h()).post('/shift/close').set(A()).send({ countedPiasters: 12000 }).expect(201)).body;
    expect(c.expectedPiasters).toBe(12000); expect(c.result).toBe('MATCH');
  });

  it('a cashier cannot move cash or open the drawer by hand', async () => {
    await request(h()).post('/shift/open').set(A(cashier)).send({ floatPiasters: 0 }).expect(201);
    await request(h()).post('/shift/drawer').set(A(cashier)).send({ kind: 'OUT', amountPiasters: 100, reason: 'x' }).expect(403);
    const r = await request(h()).post('/drawer/open').set(A(cashier)).send({}).expect(403);
    expect(r.body.message).toMatch(/صاحب المحل أو المدير/);
  });

  it('the pulse: off by default, needs a printer name, sends ESC p to that printer, and a printer failure never breaks the sale flow', async () => {
    const d = app.get(DrawerService); const calls: string[] = [];
    d.platform = 'win32'; d.runner = async p => { calls.push(p); };
    // automatic, setting off: nothing happens
    expect((await request(h()).post('/drawer/open').set(A(cashier)).send({ auto: true }).expect(201)).body).toEqual({ opened: false, reason: 'OFF' });
    expect(calls).toEqual([]);
    // by hand without a printer name: tells where to set it
    expect((await request(h()).post('/drawer/open').set(A()).send({}).expect(409)).body.message).toMatch(/اسم طابعة الدرج/);
    await request(h()).put('/settings').set(A()).send({ drawerAutoOpen: '1', drawerPrinter: 'POS-80' }).expect(200);
    expect((await request(h()).post('/drawer/open').set(A(cashier)).send({ auto: true }).expect(201)).body).toEqual({ opened: true });
    expect(calls).toEqual(['POS-80']);
    d.runner = async () => { throw new Error('no printer'); };
    expect((await request(h()).post('/drawer/open').set(A()).send({}).expect(502)).body.message).toMatch(/اتأكد/);
    d.platform = 'linux';
    expect((await request(h()).post('/drawer/open').set(A()).send({}).expect(409)).body.message).toMatch(/ويندوز/);
    expect(DRAWER_PULSE_HEX).toBe('1B700019FA');
    expect(pulseScript("a'b")).toContain("OpenPrinter('a''b'");
    expect(pulseScript('x')).toContain('0x1B,0x70,0x00,0x19,0xFA');
  });
});
