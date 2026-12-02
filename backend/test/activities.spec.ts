import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { BackupService } from '../src/backup/backup.service';
import { __testOnlySetDefaultActivity, runInActivity } from '../src/common/activity-context';

/** The four acceptance tests of activities, plus the leak test. Each one fails the build when it breaks. */
describe('activities', () => {
  let app: INestApplication, db: PrismaService, tok = '';
  const h = () => app.getHttpServer();
  const as = (a: number | null) => ({ Authorization: `Bearer ${tok}`, ...(a ? { 'x-activity': String(a) } : {}) });
  const raw = (r: any) => (globalThis as any).__noActivityHeader = r;

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "Activity","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await db.$executeRawUnsafe(`INSERT INTO "Activity"(name) VALUES ('النشاط الأساسي')`);
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' });
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` }).send({ oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    tok = l.body.token;
    await db.setting.createMany({ data: [{ key: 'setupDone', value: '1' }], skipDuplicates: true });
  });
  afterAll(async () => { __testOnlySetDefaultActivity(1); await app.close(); });

  it('a single activity: the app is told not to show the switcher', async () => {
    const r = await request(h()).get('/activities').set(as(1)).expect(200);
    expect(r.body.multiple).toBe(false);
  });

  it('1. a write with no activity fails closed: never falls back to activity 1', async () => {
    __testOnlySetDefaultActivity(null);
    try {
      await expect((async () => db.category.create({ data: { name: 'x' } as any }))()).rejects.toThrow(/نشاط/);
      await expect((async () => db.item.findMany())()).rejects.toThrow(/نشاط/);
      await expect((async () => db.$transaction(async tx => tx.sale.count()))()).rejects.toThrow(/نشاط/);
      raw(true);
      const r = await request(h()).post('/categories').set(as(null)).send({ name: 'x' });
      expect(r.status).toBe(400); expect(r.body.fix ?? r.body.message).toBeTruthy();
      expect(await runInActivity(1, () => db.category.count())).toBe(0);
    } finally { raw(false); __testOnlySetDefaultActivity(1); }
  });

  it('2. links never cross activities, and every crossing is refused', async () => {
    const two = (await request(h()).post('/activities').set(as(1)).send({ name: 'فرع 2' }).expect(201)).body.activity;
    expect((await request(h()).get('/activities').set(as(1))).body.multiple).toBe(true);
    const cat1 = (await request(h()).post('/categories').set(as(1)).send({ name: 'بقالة' }).expect(201)).body;
    const it1 = (await request(h()).post('/items').set(as(1)).send({ name: 'شاي', barcode: '111', pricePiasters: 1000, costPiasters: 700, categoryId: cat1.id }).expect(201)).body;
    // the same name and barcode are fine in the other activity: they are two shops
    const it2 = (await request(h()).post('/items').set(as(two.id)).send({ name: 'شاي', barcode: '111', pricePiasters: 1500, costPiasters: 900 }).expect(201)).body;
    // an item of activity 1 cannot be read, sold or stocked from activity 2
    expect((await request(h()).get(`/items/barcode/111`).set(as(two.id))).body.id).toBe(it2.id);
    const bad1 = await request(h()).post('/items').set(as(two.id)).send({ name: 'غلط', pricePiasters: 1, categoryId: cat1.id });
    expect(bad1.status).toBeGreaterThanOrEqual(400); expect(bad1.status).toBeLessThan(500);
    await request(h()).post('/shift/open').set(as(two.id)).send({ floatPiasters: 0 }).expect(201);
    const bad2 = await request(h()).post('/sales').set(as(two.id)).send({ lines: [{ itemId: it1.id, qty: 1 }], cashPiasters: 5000 });
    expect(bad2.status).toBeGreaterThanOrEqual(400); expect(bad2.status).toBeLessThan(500);
    const bad3 = await request(h()).post('/stock/receive').set(as(two.id)).send({ itemId: it1.id, qty: 5 });
    expect(bad3.status).toBeGreaterThanOrEqual(400); expect(bad3.status).toBeLessThan(500);
    expect((await runInActivity(1, () => db.item.findUnique({ where: { activityId_id: { activityId: 1, id: it1.id } } })))!.stock).toBe(0);
    // an activity that does not exist is refused with a fix, not a 500
    const none = await request(h()).get('/items').set(as(99));
    expect(none.status).toBe(400);
    // and the database itself refuses what code might one day let through
    await expect(db.$executeRawUnsafe(`INSERT INTO "Item"(name,"pricePiasters","activityId","categoryId") VALUES ('z',1,${two.id},${cat1.id})`)).rejects.toThrow(/foreign key/i);
    await expect(db.$executeRawUnsafe(`INSERT INTO "StockMove"("itemId",type,qty,"userId","activityId") VALUES (${it1.id},'RECEIVE',1,1,${two.id})`)).rejects.toThrow(/foreign key/i);
  });

  it('leak test: nothing of one activity shows in another, on every list', async () => {
    const two = (await request(h()).get('/activities').set(as(1))).body.activities[1].id;
    await request(h()).post('/shift/open').set(as(1)).send({ floatPiasters: 0 }).expect(201);
    const it1 = (await request(h()).get('/items/barcode/111').set(as(1))).body;
    await request(h()).post('/stock/receive').set(as(1)).send({ itemId: it1.id, qty: 9 }).expect(201);
    await request(h()).post('/sales').set(as(1)).send({ lines: [{ itemId: it1.id, qty: 1 }], cashPiasters: 1000 }).expect(201);
    await request(h()).post('/expenses/categories').set(as(1)).send({ name: 'كهرباء' });
    await request(h()).post('/parties').set(as(1)).send({ name: 'عميل أول', phone: '01011112222' });
    const lists = ['/items', '/categories', '/sales', '/parties', '/expenses', '/stock/low', '/reports/stock', '/reports/daily', '/shift/current', '/loyalty/phones'];
    for (const p of lists) {
      const a = JSON.stringify((await request(h()).get(p).set(as(1)))?.body);
      const b = JSON.stringify((await request(h()).get(p).set(as(two)))?.body);
      for (const secret of ['عميل أول', '01011112222', 'كهرباء', '"number":1,']) {
        if (a.includes(secret)) expect([p, b.includes(secret)]).toEqual([p, false]);
      }
    }
    // each activity numbers its own invoices from 1
    const s2 = await request(h()).post('/sales').set(as(two)).send({ lines: [{ itemId: (await request(h()).get('/items/barcode/111').set(as(two))).body.id, qty: 1 }], cashPiasters: 5000 });
    expect(s2.status).toBe(400); // activity 2 has no stock yet: refused, not sold from activity 1
    // the source rules: no test hook in production code, no shop-table SQL without an activity
    const files: string[] = [];
    const walk = (d: string) => readdirSync(d).forEach(f => { const p = join(d, f); statSync(p).isDirectory() ? walk(p) : p.endsWith('.ts') && files.push(p); });
    walk(join(__dirname, '..', 'src'));
    for (const f of files) {
      const t = readFileSync(f, 'utf8');
      if (!f.endsWith('activity-context.ts')) expect([f, t.includes('__testOnly')]).toEqual([f, false]);
      if (/migration|schema-push|backup/.test(f)) continue;
      for (const m of t.matchAll(/\$(?:query|execute)Raw(?:Unsafe)?[`(][^;]*?(?:FROM|UPDATE|INTO)\s+"(Item|Sale|SaleLine|StockMove|Party|PartyEntry|Purchase|Shift|StockAlert)"[^;]*;/gs)) {
        expect([f, m[0].includes('activityId')]).toEqual([f, true]);
      }
    }
  });

  it('4. backup and restore are per activity', async () => {
    const two = (await request(h()).get('/activities').set(as(1))).body.activities[1].id;
    const bk = app.get(BackupService);
    const b1 = await runInActivity(1, () => bk.create());
    expect(b1.file).toMatch(/^almarwa-a1-/);
    const before2 = await runInActivity(two, () => db.item.count());
    await runInActivity(1, async () => { await db.item.updateMany({ data: { stock: 99 } }); });
    expect((await runInActivity(1, () => db.item.findFirst()))!.stock).toBe(99);
    await runInActivity(1, () => db.shift.updateMany({ where: { closedAt: null }, data: { closedAt: new Date() } }));
    await runInActivity(two, () => db.shift.updateMany({ where: { closedAt: null }, data: { closedAt: new Date() } }));
    await runInActivity(1, () => bk.restore(b1.file));
        expect((await runInActivity(1, () => db.item.findFirst()))!.stock).toBe(8); // 9 received, 1 sold: the saved state, not the 99
    expect(await runInActivity(two, () => db.item.count())).toBe(before2); // the other activity was not touched
    // the receipt counter came back with its activity
    expect((await db.counter.findUnique({ where: { name: 'sale:1' } }))!.value).toBe(1);
    // a copy of activity 1 refuses to restore into activity 2, and says why
    await expect(runInActivity(two, () => bk.restore(b1.file))).rejects.toBeTruthy();
    expect(bk.list(two).some(f => f.file === b1.file)).toBe(false);
    expect(bk.list(1).some(f => f.file === b1.file)).toBe(true);
  });
});
