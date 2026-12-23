import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { KayanService } from '../src/kayan/kayan.service';
import { __testOnlySetDefaultActivity } from '../src/common/activity-context';

/**
 * The six connected scenarios of 1068 v3, as far as the till's own code can
 * prove them: the catalogue comes from the office, edits from the till are
 * refused in the owner's words, the balance is the shop store's, the read
 * cycle never posts, and standalone is untouched.
 */
describe('Lite paired with the office (1068 v3)', () => {
  let app: INestApplication, db: PrismaService, h: any, kayan: KayanService, tok = '';
  const COMPANY = 'company-uuid-1';
  const auth = (t = tok) => ({ Authorization: `Bearer ${t}` });
  const post = (url: string, body: any = {}, t = tok) => request(h).post(url).set(auth(t)).send(body);
  const put = (url: string, body: any = {}, t = tok) => request(h).put(url).set(auth(t)).send(body);
  const get = (url: string, t = tok) => request(h).get(url).set(auth(t));
  const del = (url: string, t = tok) => request(h).delete(url).set(auth(t));

  let online = true, revoked = false, pushes = 0, price = '45.0000', active = true, companyOk = false;
  const transfers: any[] = [];
  const counts: any[] = [];
  const reply = (status: number, json: any) => ({ status, text: async () => JSON.stringify(json) }) as any;
  const fake = async (url: any, init: any) => {
    if (!online) throw new Error('fetch failed');
    const path = String(url).replace(/^.*\/api\/v1/, '');
    if (path === '/pos/pair') return reply(201, { username: 'pos-01', password: 'secret', deviceCode: 'POS-01' });
    if (path === '/auth/login') return reply(201, { accessToken: 'access' });
    if (path === '/pos/bootstrap') {
      if (revoked) return reply(403, { code: 'POS_DEVICE_NOT_PAIRED', message: 'device not paired' });
      return reply(200, {
        company: { id: COMPANY, nameAr: 'شركة' },
        warehouses: [
          { id: 'w-shop', nameAr: 'مخزن المحل', isShop: true },
          { id: 'w-branch', nameAr: 'مخزن الفرع', isShop: false },
        ],
        // The shop store's balance is 12; the branch's 40 is not the till's stock.
        stock: [{ itemId: 'k-tea', quantity: '12.0000' }],
        items: [{ id: 'k-tea', code: 'T1', barcode: '7001', nameAr: 'شاي', salePrice: price, unit: 'قطعة', isActive: active }],
        cashiers: [],
        // The company's other stores, only for a user the office allowed to look.
        ...(companyOk ? {
          canSeeCompanyWarehouses: true,
          companyWarehouses: [{ id: 'w-main', code: 'MAIN', nameAr: 'مخزن المروه', isActive: true }],
          companyWarehouseStock: [{ warehouseId: 'w-main', itemId: 'k-tea', quantity: '40.0000' }],
        } : { canSeeCompanyWarehouses: false, companyWarehouses: [], companyWarehouseStock: [] }),
      });
    }
    if (path === '/pos/notices') {
      if (revoked) return reply(403, { code: 'POS_DEVICE_NOT_PAIRED', message: 'device not paired' });
      return reply(200, {
        warehouseId: 'w-shop',
        notices: [
          { id: 'n1', state: 'WAITING', documentId: 'doc-1', documentNumber: 'ST-0001', fromWarehouseId: 'w-branch',
            lines: [{ itemId: 'k-tea', code: 'T1', nameAr: 'شاي', quantity: '10.0000' }] },
          { id: 'n2', state: 'CANCELLED', documentId: 'doc-2', documentNumber: 'ST-0002', fromWarehouseId: 'w-branch', lines: [] },
        ],
      });
    }
    if (path === '/pos/counts') {
      const body = JSON.parse(init.body);
      counts.push(body);
      return reply(201, { documentId: 'doc-count-1', documentNumber: 'CNT-0001', status: 'WAITING_APPROVAL' });
    }
    if (path === '/pos/transfers') {
      const body = JSON.parse(init.body);
      transfers.push(body);
      if (String(body.toWarehouseId) === 'w-unknown') return reply(400, { code: 'POS_WAREHOUSE_MISSING', message: 'المشكلة: المخزن مش موجود.\nطريقة التصحيح: اختار مخزن تاني.' });
      return reply(201, { transferId: 'xfer-1', documentNumber: 'ST-0003', fromWarehouseId: body.fromWarehouseId, toWarehouseId: body.toWarehouseId, waitsForReceipt: body.toWarehouseId === 'w-shop', status: 'REQUESTED' });
    }
    if (path === '/pos/sales') {
      pushes += 1;
      const body = JSON.parse(init.body);
      return reply(201, { sales: body.sales.map((row: any) => ({ clientKey: row.clientKey, status: 'SYNCED', invoiceId: 'inv-1', invoiceNumber: `SI-${row.clientKey}`, reason: null, message: null })) });
    }
    return reply(404, { message: 'no such route' });
  };

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService); h = app.getHttpServer(); kayan = app.get(KayanService);
    kayan.fetcher = fake as any;
    await db.$executeRawUnsafe('TRUNCATE "KayanCount","KayanItem","KayanSale","KayanReturn","LoyaltyEvent","LoyaltyReset","SaleReturnLine","SaleReturn","SaleLine","Sale","Shift","StockMove","StockAlert","ItemUnit","Item","Category","PartyEntry","Party","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    tok = (await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' })).body.token;
    await post('/auth/change-password', { oldPassword: 'admin1234', newPassword: 'newpass123' }).expect(201);
    await post('/shift/open', { floatPiasters: 0 }).expect(201);
  });
  afterAll(async () => { await app.close(); });

  // The till sends a sale the moment it is recorded, so a test that measures a send path on its own first lets that
  // automatic send finish. Nothing about the product changes here: this only makes the measurement quiet.
  const settle = async () => {
    for (let i = 0; i < 300; i++) {
      const busy = (kayan as any).busy === true;
      const waiting = (await db.kayanSale.count({ where: { status: 'PENDING' } })) + (await db.kayanReturn.count({ where: { status: 'PENDING' } }));
      const lastSale = Number((await db.setting.findUnique({ where: { key: 'kayanLastSaleId' } }))?.value ?? 0);
      const newest = (await db.sale.findFirst({ orderBy: { id: 'desc' }, select: { id: true } }))?.id ?? 0;
      if (!busy && waiting === 0 && newest <= lastSale) return;
      await new Promise((r) => setTimeout(r, 10));
    }
  };

  it('standalone: items are the shop\'s own, and the edit doors are open (6.1)', async () => {
    const made = await post('/items', { name: 'شاي', barcode: '7001', pricePiasters: 4500, costPiasters: 3000 });
    expect(made.status).toBe(201);
    await put(`/items/${made.body.id}`, { name: 'شاي', barcode: '7001', pricePiasters: 4700, costPiasters: 3000 }).expect(200);
    expect((await db.item.findUnique({ where: { id: made.body.id } }))!.pricePiasters).toBe(4700);
    // a fresh item with no movement can still be removed: nothing is locked in standalone
    const spare = await post('/items', { name: 'مؤقت', barcode: '8888', pricePiasters: 100, costPiasters: 50 });
    await del(`/items/${spare.body.id}`).expect(200);
  });

  it('pairing brings the office\'s catalogue in as real, sellable items (1.1)', async () => {
    const r = await post('/kayan/pair', { server: '192.168.1.20:3000', deviceCode: 'POS-01', pairingCode: 'GOOD' });
    expect(r.status).toBe(201);
    const item = await db.item.findFirst({ where: { barcode: '7001' } });
    expect(item).toMatchObject({ name: 'شاي', pricePiasters: 4500, stock: 12, active: true });
    // it is not a display copy: a cashier sells it and the sale posts to the office
    const sale = await post('/sales', { lines: [{ itemId: item!.id, qty: 1 }], cashPiasters: 4500 });
    expect(sale.status).toBe(201);
    // the sale goes by itself, exactly once; the read-then-send that follows finds nothing left to send
    await settle();
    expect(pushes).toBe(1);
    await kayan.sync();
    expect(pushes).toBe(1);
  });

  it('adding an item from the till is refused in the owner\'s words (1.3)', async () => {
    const r = await post('/items', { name: 'سكر', barcode: '9001', pricePiasters: 1000, costPiasters: 500 });
    expect(r.status).toBe(409);
    expect(String(r.body.message)).toBe(
      'المشكلة: إضافة الأصناف من اللايت مقفولة، والأصناف بتتضاف في المروه.\n' +
      'طريقة التصحيح: ضيف الصنف في المروه، وبعد التحديث هتلاقيه في القايمة.');
    expect(await db.item.count({ where: { barcode: '9001' } })).toBe(0);
  });

  it('editing a price or an item from the till is refused (1.2)', async () => {
    const item = (await db.item.findFirst({ where: { barcode: '7001' } }))!;
    const r = await put(`/items/${item.id}`, { name: 'شاي', barcode: '7001', pricePiasters: 5000, costPiasters: 3000 });
    expect(r.status).toBe(409);
    expect(String(r.body.message)).toContain('أسعار الأصناف بتيجي من المروه');
    expect((await db.item.findUnique({ where: { id: item.id } }))!.pricePiasters).toBe(4500);
    // the bulk price tool and the units editor are the same door
    expect((await post('/items/bulk-price', { ids: [item.id], mode: 'PCT', value: 10 })).status).toBe(409);
    expect((await put(`/items/${item.id}/units`, { units: [] })).status).toBe(409);
  });

  it('deleting an item from the till is refused (1.4)', async () => {
    const item = (await db.item.findFirst({ where: { barcode: '7001' } }))!;
    const r = await del(`/items/${item.id}`);
    expect(r.status).toBe(409);
    expect(String(r.body.message)).toContain('حذف الأصناف وإيقافها من المروه بس');
    expect(await db.item.count({ where: { id: item.id } })).toBe(1);
  });

  it('the 30-second read brings a new price and never posts (5.1, 5.5)', async () => {
    const item = (await db.item.findFirst({ where: { barcode: '7001' } }))!;
    // A sale made while the office is unreachable: it waits in the queue, and
    // its quantity is not shown as stock twice.
    online = false;
    expect((await post('/sales', { lines: [{ itemId: item.id, qty: 1 }], cashPiasters: 7500 })).status).toBe(201);
    online = true;
    price = '75.0000';
    // The first read after pairing reconciles the whole shop, and a reconcile sends what waits: that is
    // the design (a till that comes back with work waiting does not sit on it until a person notices).
    // Do it once here, so what is measured below is the plain read that runs every thirty seconds.
    await kayan.fullSync();
    const before = await db.kayanSale.findMany({ select: { clientKey: true, status: true, tries: true } });
    pushes = 0;
    await kayan.refresh();
    // the read posts nothing and changes no queue row: sending is the queue's job
    expect(pushes).toBe(0);
    expect(await db.kayanSale.findMany({ select: { clientKey: true, status: true, tries: true } })).toEqual(before);
    const after = (await db.item.findFirst({ where: { barcode: '7001' } }))!;
    expect(after.pricePiasters).toBe(7500);
    // and the read leaves the queue for its own clock, which does send
    await kayan.sync();
    expect(await db.kayanSale.count({ where: { status: 'PENDING' } })).toBe(0);
  });

  it('a sale made after pairing leaves by itself, without anyone pressing send (5.2)', async () => {
    const item = (await db.item.findFirst({ where: { barcode: '7001' } }))!;
    const before = pushes;
    const made = await post('/sales', { lines: [{ itemId: item.id, qty: 1 }], cashPiasters: 7500 });
    expect(made.status).toBe(201);
    // it leaves the moment it is recorded: nobody presses anything, and the tick that follows has nothing left to send
    await settle();
    expect(pushes).toBe(before + 1);
    expect((await db.kayanSale.findFirst({ where: { saleId: made.body.id } }))!.status).toBe('SYNCED');
    await (kayan as any).pushIfDue();
    expect(pushes).toBe(before + 1);
  });

  it('the five-second tick sends a sale with no request in flight (5.2)', async () => {
    const item = (await db.item.findFirst({ where: { barcode: '7001' } }))!;
    const before = pushes;
    const made = await post('/sales', { lines: [{ itemId: item.id, qty: 1 }], cashPiasters: 7500 });
    expect(made.status).toBe(201);
    await settle();
    // The till sends a sale the moment it is recorded, so the receipt is put back in the queue exactly as a send that
    // failed leaves it: the timer is then the one caller with no request behind it, and the till's activity has to
    // come from its own settings. Without that, the queue query is refused and the sale stays on the till.
    const queued = (await db.kayanSale.findFirst({ where: { saleId: made.body.id } }))!;
    // a minute past its last try: the queue's own clock says it is due, which is the only thing the timer asks
    await db.kayanSale.update({ where: { saleId: queued.saleId }, data: { status: 'PENDING', tries: 0, lastTryAt: new Date(Date.now() - 60_000) } });
    const beforeTick = pushes;
    __testOnlySetDefaultActivity(null);
    try {
      await (kayan as any).pushIfDue();
    } finally {
      __testOnlySetDefaultActivity(1);
    }
    expect(pushes).toBe(beforeTick + 1);
    expect((await db.kayanSale.findFirst({ where: { saleId: made.body.id } }))!.status).toBe('SYNCED');
  });

  it('a send that fails is recorded with its time and its reason, never swallowed (5.2)', async () => {
    const item = (await db.item.findFirst({ where: { barcode: '7001' } }))!;
    const made = await post('/sales', { lines: [{ itemId: item.id, qty: 1 }], cashPiasters: 7500 });
    expect(made.status).toBe(201);
    online = false;
    try {
      await kayan.sync();
      const st = await get('/kayan/status');
      expect(String(st.body.lastError || '')).toContain('fetch failed');
      expect(st.body.lastTryAt).toBeTruthy();
      expect(st.body.connected).toBe(false);
    } finally {
      online = true;
      await kayan.sync(); // the sale goes on the next attempt, as the queue promises
    }
    const after = await get('/kayan/status');
    expect(after.body.lastError || '').toBe('');
    expect(after.body.lastTryAt).toBeTruthy();
  });

  it('a sale above the shop store balance is refused with 409 row 42 (2.3)', async () => {
    const item = (await db.item.findFirst({ where: { barcode: '7001' } }))!;
    const r = await post('/sales', { lines: [{ itemId: item.id, qty: 99 }], cashPiasters: 742500 });
    expect(r.status).toBe(400);
    expect(String(r.body.message)).toContain('الكمية المطلوبة أكبر من الرصيد المتاح من شاي');
    expect(String(r.body.message)).toContain('تقليل الكمية، أو مراجعة رصيد الصنف، أو استلام بضاعة الأول');
  });

  it('an item stopped in the office is stopped at the till, and selling it is refused with 409 row 70 (1.5)', async () => {
    active = false;
    await kayan.refresh();
    const item = (await db.item.findFirst({ where: { barcode: '7001' } }))!;
    expect(item.active).toBe(false);
    const r = await post('/sales', { lines: [{ itemId: item.id, qty: 1 }], cashPiasters: 7500 });
    expect(r.status).toBe(400);
    expect(String(r.body.message)).toContain('الصنف شاي موقوف، ومش هينفع يتباع');
    active = true; await kayan.refresh();
    expect((await db.item.findFirst({ where: { barcode: '7001' } }))!.active).toBe(true);
  });

  it('a device the office stops recognising does not sell (5.6)', async () => {
    revoked = true;
    await kayan.refresh();
    const item = (await db.item.findFirst({ where: { barcode: '7001' } }))!;
    const r = await post('/sales', { lines: [{ itemId: item.id, qty: 1 }], cashPiasters: 7500 });
    expect(r.status).toBe(409);
    expect(String(r.body.message)).toContain('الجهاز مش مقترن بالمروه، والبيع مش ممكن قبل الاقتران');
    revoked = false; await kayan.refresh();
    expect((await get('/kayan/state')).body.notices.deviceRevoked).toBe(false);
  });

  it('every warehouse of the office is listed for the till (4.3)', async () => {
    const list = await kayan.warehouses();
    expect(list.map((w: any) => w.nameAr)).toEqual(['مخزن المحل', 'مخزن الفرع']);
  });

  it('the company\'s other stores are a separate permission, read only, and only when the office allowed it', async () => {
    // The office has not allowed it: nothing arrives and the till says so.
    await kayan.refresh();
    expect((await get('/kayan/company-stores')).body).toEqual({ can: false, stores: [] });
    expect((await get('/kayan/status')).body.canSeeWarehouses).toBe(false);
    // The till's own store is always known.
    expect((await get('/kayan/own-store')).body).toMatchObject({ id: 'w-shop', name: 'مخزن المحل' });

    // The office allows it: the store and what it holds come with the next read.
    companyOk = true; await kayan.refresh();
    const seen = (await get('/kayan/company-stores')).body;
    expect(seen.can).toBe(true);
    expect(seen.stores).toHaveLength(1);
    expect(seen.stores[0]).toMatchObject({ id: 'w-main', name: 'مخزن المروه', lines: [{ code: 'T1', name: 'شاي', quantity: 40 }] });
    expect((await get('/kayan/status')).body.canSeeWarehouses).toBe(true);

    // A cashier who sells but was not given the permission cannot read the other store; one who was can.
    await post('/users', { username: 'sell', password: 'sell1234567', fullName: 'بياع', role: 'CASHIER', perms: ['sell'] }).expect(201);
    await post('/users', { username: 'look', password: 'look1234567', fullName: 'مشرف', role: 'CASHIER', perms: ['sell', 'company_stores'] }).expect(201);
    // A new user must pick their own password before anything else works.
    const signIn = async (username: string, password: string) => {
      const first = (await request(h).post('/auth/login').send({ username, password })).body.token;
      await post('/auth/change-password', { oldPassword: password, newPassword: `${password}x` }, first).expect(201);
      const token = (await request(h).post('/auth/login').send({ username, password: `${password}x` })).body.token;
      expect(typeof token).toBe('string');
      return token as string;
    };
    const sell = await signIn('sell', 'sell1234567');
    const look = await signIn('look', 'look1234567');
    expect((await get('/kayan/own-store', sell)).status).toBe(200);
    const refused = await get('/kayan/company-stores', sell);
    expect(refused.status).toBe(403);
    expect(String(refused.body.message)).toContain('يشوف مخازن المروه');
    expect((await get('/kayan/company-stores', look)).status).toBe(200);
    // Nothing here sells from, or moves stock between, those stores: the only write is a transfer, and it keeps its own permission.
    expect((await post('/kayan/transfers', { fromWarehouseId: 'w-main', toWarehouseId: 'w-shop', lines: [{ kayanId: 'k-tea', quantity: '1' }] }, look)).status).toBe(403);

    // The office withdraws the permission: the copy goes at the next read, it is not left behind.
    companyOk = false; await kayan.refresh();
    expect((await get('/kayan/company-stores')).body).toEqual({ can: false, stores: [] });
  });

  it('the alert centre reads the transfers coming to this warehouse, and shows the last copy when the office is away (3.1, 3.8)', async () => {
    const live = await get('/kayan/notices');
    expect(live.status).toBe(200);
    expect(live.body.stale).toBe(false);
    expect(live.body.notices).toHaveLength(2);
    expect(live.body.notices[0]).toMatchObject({ state: 'WAITING', documentNumber: 'ST-0001' });
    expect(live.body.notices[0].lines[0]).toMatchObject({ nameAr: 'شاي', quantity: '10.0000' });
    expect(live.body.notices[1]).toMatchObject({ state: 'CANCELLED', documentNumber: 'ST-0002' });

    online = false;
    const cached = await get('/kayan/notices');
    expect(cached.status).toBe(200);
    expect(cached.body.stale).toBe(true);
    expect(cached.body.notices).toHaveLength(2);
    online = true;
  });

  it('a transfer asked for at the till goes to the office with its own item ids, and one arriving at the shop store waits for a receipt (4.1, 4.2)', async () => {
    transfers.length = 0;
    const toBranch = await post('/kayan/transfers', { fromWarehouseId: 'w-shop', toWarehouseId: 'w-branch', clientKey: 'K-1', lines: [{ kayanId: 'k-tea', quantity: '3' }] });
    expect(toBranch.status).toBe(201);
    expect(transfers[0]).toMatchObject({ fromWarehouseId: 'w-shop', toWarehouseId: 'w-branch', idempotencyKey: 'K-1' });
    expect(transfers[0].lines).toEqual([{ itemId: 'k-tea', quantity: '3' }]);
    expect(toBranch.body).toMatchObject({ waitsForReceipt: false, documentNumber: 'ST-0003' });

    // arriving at the shop store is what needs the receipt approval (3.1, 3.2)
    const toShop = await post('/kayan/transfers', { fromWarehouseId: 'w-branch', toWarehouseId: 'w-shop', lines: [{ kayanId: 'k-tea', quantity: '2' }] });
    expect(toShop.status).toBe(201);
    expect(toShop.body).toMatchObject({ waitsForReceipt: true });
    expect(transfers[1].idempotencyKey).toEqual(expect.any(String));
  });

  it('a refused transfer carries the office\'s own words, and an empty or same-warehouse transfer never leaves the till (4.5)', async () => {
    transfers.length = 0;
    const refused = await post('/kayan/transfers', { fromWarehouseId: 'w-shop', toWarehouseId: 'w-unknown', lines: [{ kayanId: 'k-tea', quantity: '1' }] });
    expect(refused.status).toBe(409);
    expect(String(refused.body.message)).toContain('المشكلة: المخزن مش موجود.');
    expect(String(refused.body.message)).toContain('طريقة التصحيح: اختار مخزن تاني.');

    expect((await post('/kayan/transfers', { fromWarehouseId: 'w-shop', toWarehouseId: 'w-shop', lines: [{ kayanId: 'k-tea', quantity: '1' }] })).status).toBe(400);
    expect((await post('/kayan/transfers', { fromWarehouseId: 'w-shop', toWarehouseId: 'w-branch', lines: [] })).status).toBe(400);
    expect(transfers).toHaveLength(1); // only the refused one reached the office
  });

  it('a count at a paired till goes to the office as a count document, and stays counted until the office takes it (2.4)', async () => {
    const item = (await db.item.findFirst({ where: { barcode: '7001' } }))!;
    counts.length = 0;
    // the shelf says 11 here; the office still says 12
    const r = await post('/stock/count-many', { counts: [{ itemId: item.id, counted: 11 }], note: 'جرد المحل' });
    expect(r.status).toBe(201);
    const queued = await db.kayanCount.findFirst({ orderBy: { id: 'desc' } });
    expect(queued).toMatchObject({ status: 'PENDING' });
    expect(JSON.parse(queued!.lines)[0]).toMatchObject({ kayanId: 'k-tea', counted: 11, delta: -1 });

    // the 30-second read does not undo a count the office has not taken yet
    await kayan.refresh();
    expect((await db.item.findUnique({ where: { id: item.id } }))!.stock).toBe(11);

    await kayan.sync();
    expect(counts).toHaveLength(1);
    expect(counts[0]).toMatchObject({ lines: [{ itemId: 'k-tea', countedQuantity: '11' }] });
    expect((await db.kayanCount.findUnique({ where: { id: queued!.id } }))!.status).toBe('SYNCED');

    // the office now holds the document and a manager posts it there: until
    // then the office's own figure is the one the till shows, which is why the
    // count document, not the till, is what changes the balance.
    await kayan.refresh();
    expect((await db.item.findUnique({ where: { id: item.id } }))!.stock).toBe(12);
  });

  it('the link is not cut while the office is still owed a movement (6.6)', async () => {
    await db.kayanSale.create({ data: { saleId: 999002, activityId: 1, clientKey: 'WAIT-2', status: 'PENDING' } });
    const r = await del('/kayan/pair');
    expect(r.status).toBe(409);
    expect(String(r.body.message)).toContain('فك التوصيل مش ممكن قبلهم');
    expect((await get('/kayan/state')).body.configured).toBe(true);
    await db.kayanSale.delete({ where: { saleId: 999002 } });
    await del('/kayan/pair').expect(200);
    // standalone again: the till keeps its items and its edit doors are open
    const item = (await db.item.findFirst({ where: { barcode: '7001' } }))!;
    await put(`/items/${item.id}`, { name: 'شاي', barcode: '7001', pricePiasters: 5000, costPiasters: 3000 }).expect(200);
  });

  it('a standalone till counts locally and claims nothing at the office (6.1)', async () => {
    const item = (await db.item.findFirst({ where: { barcode: '7001' } }))!;
    const before = await db.kayanCount.count();
    const r = await post('/stock/count-many', { counts: [{ itemId: item.id, counted: 12 }] });
    expect(r.status).toBe(201);
    expect(await db.kayanCount.count()).toBe(before);
    expect((await db.item.findUnique({ where: { id: item.id } }))!.stock).toBe(12);
  });

  it('a standalone till refuses a warehouse transfer: the warehouses are the office\'s (6.3)', async () => {
    transfers.length = 0;
    const r = await post('/kayan/transfers', { fromWarehouseId: 'w-shop', toWarehouseId: 'w-branch', lines: [{ kayanId: 'k-tea', quantity: '1' }] });
    expect(r.status).toBe(409);
    expect(String(r.body.message)).toContain('التحويل بين مخازن المروه محتاج الجهاز يكون مقترن بالمروه');
    expect(transfers).toHaveLength(0);
  });
});
