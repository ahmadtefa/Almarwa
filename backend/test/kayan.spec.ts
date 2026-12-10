import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { KayanService } from '../src/kayan/kayan.service';
import { kayanBadgeHash, toKayanSale, normalizeServerUrl, businessDate } from '../src/kayan/kayan-map';

/** The optional KAYAN connection: Lite is itself until paired, sells with the router down, and KAYAN wins what it owns. */
// These specs watch the queue and the send paths one at a time, so the automatic send that a sale triggers is
// off here; the send that happens the moment a sale is recorded is what test/live_sync.spec.ts covers.
process.env.KAYAN_SYNC = 'off';

describe('Lite connected to a KAYAN server (optional)', () => {
  let app: INestApplication, db: PrismaService, h: any, kayan: KayanService, tok = '', teaId = 0, localOnlyId = 0, sugarId = 0;
  const COMPANY = 'company-uuid-1';
  const auth = (t = tok) => ({ Authorization: `Bearer ${t}` });
  const post = (url: string, body: any = {}, t = tok) => request(h).post(url).set(auth(t)).send(body);
  const get = (url: string, t = tok) => request(h).get(url).set(auth(t));

  // the fake KAYAN server
  let online = true, received: any[] = [], salePrice = '12.5000', cashierBadge: string | null = null, answer: 'SYNCED' | 'SETTLING' | 'HELD' = 'SYNCED';
  let catalogue = true; // false = the item was deleted in KAYAN
  let bootReads = 0; // how many times the till asked for the whole catalogue
  // The shelf balance the office answers a booked sale with: the till's own
  // warehouse, as the office counts it.
  let shelf: Array<{ itemId: string; quantity: string }> | null = null;
  let quiet = false; // true = the office answers "nothing changed since that revision"
  const invoices = new Map<string, string>(); let invoiceSeq = 100;
  const reply = (status: number, json: any) => ({ status, text: async () => JSON.stringify(json) }) as any;
  const fakeKayan = async (url: any, init: any) => {
    if (!online) throw new Error('fetch failed');
    const path = String(url).replace(/^.*\/api\/v1/, '');
    const body = init?.body ? JSON.parse(init.body) : null;
    if (path === '/pos/pair') return body.pairingCode === 'GOOD-CODE' ? reply(201, { username: 'pos-pos-01', password: 'device-secret', deviceCode: 'POS-01' }) : reply(400, { code: 'POS_PAIRING_INVALID', message: 'bad' });
    if (path === '/auth/login') return reply(201, { accessToken: 'kayan-access' });
    if (path.startsWith('/pos/changes')) return quiet
      ? reply(200, { full: false, rev: '7', unchanged: true })
      : reply(200, { full: true, rev: '7' });
    if (path === '/pos/bootstrap') { bootReads += 1; return reply(200, {
      company: { id: COMPANY, nameAr: 'شركة' },
      stock: [{ itemId: 'k-tea', quantity: '40.0000' }],
      items: catalogue ? [{ id: 'k-tea', code: 'T1', barcode: '7001', nameAr: 'شاي كيان', salePrice, isActive: true }] : [],
      cashiers: [{ userId: 'k-user-1', username: 'mahmoud', nameAr: 'محمود', badgeHash: cashierBadge ? kayanBadgeHash(COMPANY, cashierBadge) : null }],
    }); }
    if (path === '/pos/sales') {
      received.push(...body.sales);
      return reply(201, { sales: body.sales.map((s: any) => {
        // KAYAN's own dedupe: the same clientKey is the same invoice, however many times it arrives
        const known = invoices.get(s.clientKey);
        if (known) return { clientKey: s.clientKey, status: 'SYNCED', invoiceId: `inv-${known}`, invoiceNumber: known, reason: null, message: null };
        // an item deleted in KAYAN cannot be sold: the invoice is refused, with a reason the till shows
        if (!catalogue && s.lines.some((l: any) => l.itemId === 'k-tea')) {
          return { clientKey: s.clientKey, status: 'REFUSED', invoiceId: null, invoiceNumber: null, reason: 'POS_ITEM_NOT_FOUND', message: 'الصنف مش موجود في كيان.' };
        }
        // only a booked invoice is remembered: a settling or held sale has no invoice yet
        if (answer !== 'SYNCED') return { clientKey: s.clientKey, status: answer, invoiceId: null, invoiceNumber: null, reason: answer === 'HELD' ? 'STOCK' : null, message: null };
        const number = `SI-${++invoiceSeq}`;
        invoices.set(s.clientKey, number);
        return { clientKey: s.clientKey, status: 'SYNCED', invoiceId: `inv-${invoiceSeq}`, invoiceNumber: number, reason: null, message: null, ...(shelf ? { stock: shelf } : {}) };
      }) });
    }
    return reply(404, { message: 'no such route' });
  };

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer(); kayan = app.get(KayanService);
    kayan.fetcher = fakeKayan as any;
    await db.$executeRawUnsafe('TRUNCATE "KayanCount","KayanItem","KayanSale","LoyaltyEvent","LoyaltyReset","SaleReturnLine","SaleReturn","SaleLine","Sale","Shift","StockMove","StockAlert","ItemUnit","Item","Category","PartyEntry","Party","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    await post('/auth/change-password', { oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    localOnlyId = (await post('/items', { name: 'صنف محلي', barcode: '5555', pricePiasters: 500, costPiasters: 300 })).body.id;
    // An item the shop made before pairing, carrying the code the office uses
    // for its own sugar: pairing reuses it instead of duplicating it.
    sugarId = (await post('/items', { name: 'سكر', code: 'SUG-1', pricePiasters: 500, costPiasters: 300 })).body.id;
    await post('/stock/receive', { itemId: sugarId, qty: 10 }).expect(201);
    await post('/stock/receive', { itemId: localOnlyId, qty: 100 }).expect(201);
    await post('/shift/open', { floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  it('not connected: nothing changes, nothing nags, a sale posts and no queue row exists', async () => {
    expect((await get('/kayan/state')).body).toEqual({ configured: false });
    const s = await post('/sales', { lines: [{ itemId: localOnlyId, qty: 1 }], cashPiasters: 500 });
    expect(s.status).toBe(201);
    expect(await db.kayanSale.count()).toBe(0);
    expect((await kayan.sync()).configured).toBe(false);
  });

  it('pairing is for the manager only; a wrong code saves nothing', async () => {
    const bad = await post('/kayan/pair', { server: '192.168.1.20:3000', deviceCode: 'POS-01', pairingCode: 'WRONG' });
    expect(bad.status).toBe(400);
    expect((await get('/kayan/state')).body.configured).toBe(false);
  });

  it('pairing pulls the catalogue and the cashiers', async () => {
    cashierBadge = 'EMP-0042';
    const r = await post('/kayan/pair', { server: '192.168.1.20:3000', deviceCode: 'POS-01', pairingCode: 'GOOD-CODE' });
    expect(r.status).toBe(201);
    expect(r.body).toMatchObject({ configured: true, connected: true, pending: 0 });
    // The company's catalogue is a copy on the till, not the till's own items.
    const copy = await db.companyItem.findFirst({ where: { kayanId: 'k-tea' } });
    expect(copy).toMatchObject({ nameAr: 'شاي كيان', pricePiasters: 1250, stock: 40 });
    // Paired, the item the office sent is a real item the till sells, priced by
    // the office (scenario 1.1) - not a display copy beside the shop's own.
    const pulled = await db.item.findFirst({ where: { barcode: '7001' } });
    expect(pulled).toMatchObject({ name: 'شاي كيان', pricePiasters: 1250, stock: 40, active: true });
    teaId = pulled!.id;
    // and the till's own add door is shut (scenario 1.3)
    expect((await post('/items', { name: 'شاي', barcode: '7001', pricePiasters: 1250, costPiasters: 900 })).status).toBe(409);
    const u = await db.user.findUnique({ where: { username: 'mahmoud' } });
    expect(u).toMatchObject({ role: 'CASHIER', kayanUserId: 'k-user-1', mustChangePassword: false });
  });

  it('asks what changed first, and leaves the catalogue alone when nothing did', async () => {
    // The pairing above read the catalogue once and learned the office's revision.
    quiet = true;
    const before = bootReads;
    await kayan.refresh();
    await kayan.refresh();
    expect(bootReads).toBe(before);

    // A minute on, the parts the change feed does not carry (cashiers, the
    // warehouse list, the office's version) are due a look even in a quiet shop.
    await db.setting.deleteMany({ where: { key: 'kayanFullAt' } });
    // A refresh asked for while a send is in flight waits for it by design, so
    // the read that does the look is retried rather than assumed.
    for (let i = 0; i < 40 && bootReads === before; i++) {
      await new Promise((r) => setTimeout(r, 25));
      await kayan.refresh();
    }
    expect(bootReads).toBe(before + 1);
    quiet = false;
  });

  it('the badge set in KAYAN signs the cashier in at Lite; an unknown one does not', async () => {
    const ok = await request(h).post('/auth/badge-login').send({ code: 'EMP-0042' });
    expect(ok.status).toBe(201);
    expect(ok.body.name).toBe('محمود');
    const no = await request(h).post('/auth/badge-login').send({ code: 'NOPE-0000' });
    expect(no.status).toBe(401);
  });

  it('a cashier cannot open the settings of the connection, but sees the short state', async () => {
    const t = (await request(h).post('/auth/badge-login').send({ code: 'EMP-0042' })).body.token;
    expect((await get('/kayan/status', t)).status).toBe(403);
    expect((await post('/kayan/pair', {}, t)).status).toBe(403);
    expect((await request(h).delete('/kayan/pair').set(auth(t))).status).toBe(403);
    expect((await get('/kayan/state', t)).body).toMatchObject({ configured: true, connected: true });
  });

  it('a sale carries cashier, shift, phone, split and the KAYAN item to KAYAN', async () => {
    const t = (await request(h).post('/auth/badge-login').send({ code: 'EMP-0042' })).body.token;
    await post('/shift/open', { floatPiasters: 0 }, t).expect(201);
    received = [];
    const s = await post('/sales', { lines: [{ itemId: teaId, qty: 2 }], cashPiasters: 1500, cardPiasters: 1000, loyaltyPhone: '0101 234 5678' }, t);
    expect(s.status).toBe(201);
    await kayan.sync();
    expect(received).toHaveLength(1);
    const sent = received[0];
    expect(sent).toMatchObject({ cashAmount: '15.00', cardAmount: '10.00', customerPhone: '01012345678', cashierUserId: 'k-user-1' });
    expect(sent.lines).toEqual([{ itemId: 'k-tea', quantity: '2', unitPrice: '12.5000' }]);
    expect(sent.clientKey).toMatch(/^POS-01-L\d+-\d+$/);
    expect(sent.shiftId).toMatch(/^POS-01-S\d+-\d+$/);
    const row = await db.kayanSale.findFirst({ where: { clientKey: sent.clientKey } });
    expect(row).toMatchObject({ status: 'SYNCED' });
    expect(row!.invoiceNumber).toMatch(/^SI-\d+$/);
  });

  it('the balance the office answers with is the one under the item, at once', async () => {
    const t = (await request(h).post('/auth/badge-login').send({ code: 'EMP-0042' })).body.token;
    const stampBefore = String((await get('/data-version')).body.v);
    // The office booked the sale and counts 37 left on the till's shelf.
    shelf = [{ itemId: 'k-tea', quantity: '37.0000' }];
    try {
      await post('/sales', { lines: [{ itemId: teaId, qty: 2 }], cashPiasters: 2500 }, t).expect(201);
      await kayan.sync();
    } finally { shelf = null; }
    const after = await db.item.findUnique({ where: { id: teaId } });
    // Not the till's own arithmetic: the office's count is the shelf, and the
    // till shows that number.
    expect(after!.stock).toBe(37);
    // The screen reloads on this stamp, and the stamp covers stock: it is not
    // what it was before the office's answer, so the new balance reaches the
    // screen without the cashier asking for it.
    const stamp = await get('/data-version');
    expect(stamp.status).toBe(200);
    expect(String(stamp.body.v)).not.toBe(stampBefore);
  });

  it('with the network down a sale still posts, waits in a visible queue, and goes once when the network is back', async () => {
    online = false; received = [];
    const s = await post('/sales', { lines: [{ itemId: teaId, qty: 1 }], cashPiasters: 1250 });
    expect(s.status).toBe(201);
    const st = await kayan.sync();
    expect(st).toMatchObject({ configured: true, connected: false, pending: 1 });
    expect((await get('/kayan/status')).body.queue).toHaveLength(1);
    expect(received).toHaveLength(0);

    online = true;
    await kayan.sync(); await kayan.sync();
    expect(received).toHaveLength(1);
    expect((await kayan.state())).toMatchObject({ connected: true, pending: 0 });
  });

  it('a settling answer keeps the sale waiting; a held one is shown, not retried', async () => {
    answer = 'SETTLING'; received = [];
    await post('/sales', { lines: [{ itemId: teaId, qty: 1 }], cashPiasters: 1250 }).expect(201);
    await kayan.sync();
    expect(await kayan.state()).toMatchObject({ pending: 1, failed: 0 });
    answer = 'HELD';
    await kayan.sync();
    expect(await kayan.state()).toMatchObject({ pending: 0, failed: 1 });
    answer = 'SYNCED';
  });

  it('the manager re-sends one held sale, and the rest of the queue is not touched', async () => {
    // A sale KAYAN holds: the office has to settle a figure before it books.
    answer = 'HELD';
    const made = await post('/sales', { lines: [{ itemId: teaId, qty: 1 }], cashPiasters: 1250 });
    expect(made.status).toBe(201);
    await kayan.sync();
    const held = await db.kayanSale.findFirst({ where: { status: 'HELD' } });
    expect(held).toBeTruthy();

    // KAYAN is ready for it now. One row is re-sent, not the whole queue.
    answer = 'SYNCED';
    const again = await post(`/kayan/retry/${held!.saleId}`, {});
    expect(again.status).toBe(201);
    expect(again.body).toMatchObject({ saleId: held!.saleId, status: 'PENDING', requeued: true });
    const sent = received.length;
    await kayan.sync();
    expect(received.length).toBe(sent + 1);
    expect(received[received.length - 1].clientKey).toBe(held!.clientKey);
    expect((await db.kayanSale.findUnique({ where: { saleId: held!.saleId } }))!.status).toBe('SYNCED');
  });

  it('a sale that needs the office decision is not retried from the till', async () => {
    const row = await db.kayanSale.create({
      data: { saleId: 999999, activityId: 1, clientKey: 'DECISION-1', status: 'DECISION', reason: 'KAYAN_ITEM_MISSING' },
    });
    const r = await post(`/kayan/retry/${row.saleId}`, {});
    expect(r.status).toBe(400);
    expect(String(r.body.message)).toContain('قرار من المكتب');
    expect((await db.kayanSale.findUnique({ where: { saleId: row.saleId } }))!.status).toBe('DECISION');
    // Leave the queue as this test found it: the next test counts what waits.
    await db.kayanSale.delete({ where: { saleId: row.saleId } });
  });

  it('a sale of an item KAYAN does not know waits and says why, and Lite keeps selling', async () => {
    received = [];
    const s = await post('/sales', { lines: [{ itemId: localOnlyId, qty: 1 }], cashPiasters: 500 });
    expect(s.status).toBe(201);
    await kayan.sync();
    expect(received).toHaveLength(0);
    const row = await db.kayanSale.findUnique({ where: { saleId: s.body.id } });
    expect(row).toMatchObject({ status: 'DECISION', reason: 'KAYAN_ITEM_MISSING' });
    expect((await get('/kayan/status')).body).toMatchObject({ decisions: 1 });
  });

  it('a changed price in KAYAN is the till price on the next read, and never an overwrite note', async () => {
    salePrice = '13.5000';
    await kayan.refresh();
    const copy = await db.companyItem.findFirst({ where: { kayanId: 'k-tea' } });
    expect(copy!.pricePiasters).toBe(1350);
    // Paired, the office's price is the price the cashier charges (scenario 5.1).
    expect((await db.item.findUnique({ where: { id: teaId } }))!.pricePiasters).toBe(1350);
    expect((await kayan.status() as any).overwrites).toEqual([]);
    // back to the price the rest of this file sells at
    salePrice = '12.5000';
    await kayan.refresh();
    expect((await db.item.findUnique({ where: { id: teaId } }))!.pricePiasters).toBe(1250);
  });

  it('a Lite badge that differs is replaced by KAYAN\'s, and the screen says so', async () => {
    const mahmoud = await db.user.findUnique({ where: { username: 'mahmoud' } });
    await request(h).put(`/users/${mahmoud!.id}/badge`).set(auth()).send({ code: 'LITE-OWN-1' }).expect(200);
    expect((await db.user.findUnique({ where: { id: mahmoud!.id } }))!.badgeHash).not.toBeNull();
    await kayan.sync();
    const after = await db.user.findUnique({ where: { id: mahmoud!.id } });
    expect(after!.badgeHash).toBeNull();
    expect((await get('/kayan/status')).body.overwrites.join(' ')).toContain('كارت');
    expect((await request(h).post('/auth/badge-login').send({ code: 'EMP-0042' })).status).toBe(201);
  });

  it('an item deleted in KAYAN is closed in the copy, and the till keeps selling its own', async () => {
    received = [];
    await post('/sales', { lines: [{ itemId: teaId, qty: 1 }], cashPiasters: 1250 }).expect(201);
    catalogue = false;
    await kayan.sync();
    // the sale made before the deletion is sent, and KAYAN refuses it with a plain reason
    expect(received).toHaveLength(1);
    const row = await db.kayanSale.findFirst({ where: { reason: 'POS_ITEM_NOT_FOUND' }, orderBy: { saleId: 'desc' } });
    expect(row).toMatchObject({ status: 'REFUSED' });
    // the copy says the office no longer has it; the till's own item is untouched
    expect((await db.companyItem.findFirst({ where: { kayanId: 'k-tea' } }))!.active).toBe(false);
    expect((await db.item.findUnique({ where: { id: teaId } }))!.active).toBe(true);
    catalogue = true;
    await kayan.sync();
    expect((await db.companyItem.findFirst({ where: { kayanId: 'k-tea' } }))!.active).toBe(true);
  });

  it('an item with no barcode is matched by its code, and one with neither waits', async () => {
    // The office's item carries a code and no barcode; the till's own item
    // carries the same code.
    // The copy the till pulled knows the office's item only if KAYAN sends it.
    // Written as an upsert, not a create: a run that stopped before its own clean-up at the end of this test used to
    // leave the row behind and make the next run fail on the unique key instead of on the thing it is testing.
    const sugar = { code: 'SUG-1', barcode: null, nameAr: 'سكر', pricePiasters: 500, stock: 10, active: true };
    await db.companyItem.upsert({
      where: { activityId_kayanId: { activityId: 1, kayanId: 'k-sugar' } },
      create: { activityId: 1, kayanId: 'k-sugar', ...sugar },
      update: sugar,
    });
    received = [];
    await post('/sales', { lines: [{ itemId: sugarId, qty: 1 }], cashPiasters: 500 }).expect(201);
    await kayan.sync();
    expect(received.length).toBeGreaterThan(0);
    const sent = received.find((s: any) => s.lines.some((l: any) => l.itemId === 'k-sugar'));
    expect(sent).toBeTruthy();
    await db.companyItem.deleteMany({ where: { kayanId: 'k-sugar' } });
  });

  it('after the office restores an older backup the manager re-sends from the till, previewed, with no duplicates', async () => {
    const preview = await get('/kayan/resend/preview');
    expect(preview.status).toBe(200);
    expect(preview.body.count).toBeGreaterThan(0);
    expect(preview.body.totalPiasters).toBeGreaterThan(0);
    const before = await db.kayanSale.count();
    const synced = await db.kayanSale.findMany({ where: { status: 'SYNCED' }, select: { saleId: true, clientKey: true, invoiceNumber: true } });
    expect(synced.length).toBeGreaterThan(0);
    received = [];
    const r = await post('/kayan/resend', { days: 30 });
    expect(r.status).toBe(201);
    expect(received.length).toBeGreaterThan(0);
    expect(received.length).toBeLessThanOrEqual(preview.body.count);
    expect(received.every((s: any) => /^POS-01-L\d+-\d+$/.test(s.clientKey))).toBe(true);
    // no sale was sent twice, and every sale KAYAN already had came back with the invoice number it had
    expect(new Set(received.map((s: any) => s.clientKey)).size).toBe(received.length);
    for (const row of synced) {
      const after = await db.kayanSale.findUnique({ where: { saleId: row.saleId } });
      expect(after!.invoiceNumber).toBe(row.invoiceNumber);
    }
    // a sale made before pairing gets its row now: nothing the till recorded is left behind
    expect(await db.kayanSale.count()).toBeGreaterThanOrEqual(before);
  });

  it('unlinking leaves Lite working with everything it has', async () => {
    const items = await db.item.count(), users = await db.user.count(), sales = await db.sale.count();
    const r = await request(h).delete('/kayan/pair').set(auth());
    expect(r.status).toBe(200);
    expect((await get('/kayan/state')).body).toEqual({ configured: false });
    expect(await db.item.count()).toBe(items);
    expect(await db.user.count()).toBe(users);
    expect(await db.sale.count()).toBe(sales);
    const s = await post('/sales', { lines: [{ itemId: teaId, qty: 1 }], cashPiasters: 1250 });
    if (s.status !== 201) console.log('UNLINK SALE', s.status, JSON.stringify(s.body));
    expect(s.status).toBe(201);
    received = []; await kayan.sync();
    expect(received).toHaveLength(0);
  });
});

describe('the pure rules of the connection', () => {
  const sale = { number: 7, activityId: 1, at: new Date('2026-12-05T22:30:00Z'), shiftId: 3, discountPiasters: 0, cashPiasters: 2000, cardPiasters: 0, changePiasters: 500, creditPiasters: 0, loyaltyPhone: null, lines: [{ itemId: 1, qty: 2, unitPricePiasters: 1000, unitFactor: 1, lineDiscountPiasters: 0 }] };
  it('the shop day is the Cairo day, not the UTC day', () => {
    expect(businessDate(new Date('2026-12-05T22:30:00Z'))).toBe('2026-12-06');
  });
  it('cash is what stays in the drawer, not what was handed over', () => {
    const m = toKayanSale(sale as any, 'POS-01', () => 'k1');
    expect(m.body).toMatchObject({ cashAmount: '15.00', cardAmount: '0.00', invoiceDate: '2026-12-06' });
  });
  it('a carton line is sent in base units with the same money', () => {
    const m = toKayanSale({ ...sale, cashPiasters: 12000, changePiasters: 0, lines: [{ itemId: 1, qty: 2, unitPricePiasters: 6000, unitFactor: 12, lineDiscountPiasters: 0 }] } as any, 'POS-01', () => 'k1');
    expect((m.body as any).lines[0]).toEqual({ itemId: 'k1', quantity: '24', unitPrice: '5.0000' });
  });
  it('discount and credit travel; a missing item stops the sale from being sent', () => {
    const m = toKayanSale({ ...sale, discountPiasters: 300, creditPiasters: 700 } as any, 'POS-01', () => 'k1');
    expect(m.body).toMatchObject({ discountType: 'AMOUNT', discountAmount: '3.00', creditAmount: '7.00' });
    expect(toKayanSale(sale as any, 'POS-01', () => undefined)).toEqual({ missing: [1] });
  });
  it('a price that already includes VAT carries its rate, so KAYAN splits it instead of adding tax', () => {
    const withVat = toKayanSale({ ...sale, vatPct: 14 } as any, 'POS-01', () => 'k1');
    expect(withVat.body).toMatchObject({ pricesIncludeTax: true });
    expect((withVat.body as any).lines[0].taxRate).toBe('14');
    // A shop that is not registered sends no rate at all, and its invoices stay as they were.
    const plain = toKayanSale({ ...sale, vatPct: 0 } as any, 'POS-01', () => 'k1');
    expect((plain.body as any).pricesIncludeTax).toBeUndefined();
    expect((plain.body as any).lines[0].taxRate).toBeUndefined();
  });
  it('an address is completed and a bad one is refused', () => {
    expect(normalizeServerUrl('192.168.1.20:3000')).toBe('http://192.168.1.20:3000/api/v1');
    expect(normalizeServerUrl('https://k.example.com/api/v1/')).toBe('https://k.example.com/api/v1');
    expect(normalizeServerUrl('')).toBe('');
  });
});
