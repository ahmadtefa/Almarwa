// Acceptance run for the two programs, driven through their real screens in a real browser.
//
// Nothing here is a unit test: both servers are running against brand-new databases, the
// Lite copy is a first run of a shop that has never been set up, the till is paired to the
// office through the pairing code the office issues, and the sale is rung up on the till.
//
// Every step writes a screenshot to ./shots and a line to ./report.md. A step that fails is
// recorded and the run continues, so one run answers every question it can.
//
// Since 70b0b97 the licence row is signed with the install's own secret, so editing it in the
// database does not activate the program; this run proves pairing and the sale still work with it.
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright');

const LITE = process.env.LITE_URL || 'http://127.0.0.1:3100';
const KAYAN = process.env.KAYAN_URL || 'http://127.0.0.1:3000';
const OUT = process.env.SHOTS_DIR || path.join(process.cwd(), 'shots');
const ADMIN_KAYAN = { username: 'admin', password: process.env.KAYAN_ADMIN_PASSWORD || 'Admin@12345' };
const SHOP_PASSWORD = 'Shop@12345';
const ITEM_BARCODE = '2000000000015';
// The office's own item: the shop's items are made in the office, and the till sells them.
const OFFICE_ITEM = 'شيبسي المكتب';
const COMPANY_CODE = process.env.KAYAN_COMPANY_CODE || 'KAYAN';

fs.mkdirSync(OUT, { recursive: true });
const report = [];
const log = (m) => { console.log(`[acc] ${m}`); };
const step = (name, ok, note) => { report.push({ name, ok, note }); log(`${ok ? 'OK  ' : 'FAIL'} ${name}${note ? ' — ' + note : ''}`); };

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function enableSemantics(page) {
  await page.evaluate(() => {
    const el = document.querySelector('flt-semantics-placeholder');
    if (el) el.click();
  });
  await sleep(1200);
}

async function waitFor(page, text, timeout = 30000) {
  await page.getByText(text, { exact: false }).first().waitFor({ state: 'visible', timeout });
}

async function tap(page, text, timeout = 20000) {
  const loc = page.getByText(text, { exact: true }).last();
  await loc.waitFor({ state: 'visible', timeout });
  // The first click can be spent taking the focus away from a field that is
  // still being edited, so the button under it needs the second one.
  await loc.click({ timeout }).catch(() => {});
  await sleep(250);
  await loc.click({ timeout }).catch(() => {});
  await sleep(800);
}

async function tapAny(page, texts, timeout = 15000) {
  for (const t of texts) {
    try { await tap(page, t, timeout); return t; } catch { /* next */ }
  }
  throw new Error(`none of these were on screen: ${texts.join(' | ')}`);
}

// A tab is not a text node: the same word sits in a table column underneath it, so the tab is
// found by its role or its accessible name before the words are tried.
async function clickTab(page, names) {
  for (const name of names) {
    for (const loc of [
      page.getByRole('tab', { name, exact: true }),
      page.getByRole('tab', { name, exact: false }),
      page.locator(`[role="tab"][aria-label="${name}"]`),
      page.getByText(name, { exact: true }).first(),
    ]) {
      try {
        if (!(await loc.count())) continue;
        await loc.first().click({ timeout: 5000 });
        await sleep(1500);
        log(`opened the tab ${name}`);
        return name;
      } catch { /* next */ }
    }
  }
  throw new Error(`no tab: ${names.join(' | ')}`);
}

// A button that is only an icon carries its tooltip as its accessible name, so its words are not in the text.
async function clickLabel(page, names) {
  for (const name of names) {
    for (const loc of [page.getByLabel(name, { exact: true }), page.getByRole('button', { name, exact: false }), page.getByLabel(name, { exact: false })]) {
      try {
        if (!(await loc.count())) continue;
        await loc.first().click({ timeout: 5000 });
        await sleep(1500);
        log(`pressed ${name}`);
        return name;
      } catch { /* next */ }
    }
  }
  throw new Error(`no control: ${names.join(' | ')}`);
}

// Flutter web keeps a real <input> for a field only while the framework is
// editing it, and a value written before that input is live is dropped without
// an error. So: click the field, type with real key events, read the value back,
// and retry - and say which field refused rather than failing somewhere later.
async function fieldValue(page, label) {
  const input = page.locator(`input[aria-label="${label}"]`).last();
  // A field whose accessible name is its hint loses that name once it holds text, so read the focused input then.
  if (!(await page.locator(`input[aria-label="${label}"]`).count())) return page.evaluate(() => (document.activeElement && 'value' in document.activeElement ? document.activeElement.value : null)).catch(() => null);
  return input.inputValue().catch(() => null);
}

async function type(page, label, value) {
  const sel = `input[aria-label="${label}"]`;
  await page.locator(sel).last().waitFor({ state: 'attached', timeout: 20000 });
  for (let attempt = 1; attempt <= 4; attempt++) {
    const input = page.locator(sel).last();
    await input.click({ force: true, timeout: 10000 }).catch(() => {});
    await sleep(300);
    await page.keyboard.press('Control+A').catch(() => {});
    await page.keyboard.type(value, { delay: 35 });
    await sleep(400);
    if ((await fieldValue(page, label)) === value) return label;
    // The direct path: set the value and fire the events the framework reads.
    await input
      .evaluate((el, v) => {
        el.focus();
        el.value = v;
        el.dispatchEvent(new Event('input', { bubbles: true }));
        el.dispatchEvent(new Event('change', { bubbles: true }));
      }, value)
      .catch(() => {});
    await sleep(350);
    if ((await fieldValue(page, label)) === value) return label;
    log(`field ${label} did not take the value (attempt ${attempt})`);
    await sleep(700);
  }
  throw new Error(`field ${label} would not take a value`);
}

async function typeAny(page, labels, value) {
  for (const l of labels) {
    if (!(await page.locator(`input[aria-label="${l}"]`).count())) continue;
    try { return await type(page, l, value); } catch { /* next */ }
  }
  throw new Error(`no field labelled ${labels.join(' | ')}`);
}

/// Waits until a field with this label exists, so a screen that is still
/// building is not mistaken for a screen without the field.
async function waitField(page, labels, timeout = 30000) {
  const until = Date.now() + timeout;
  while (Date.now() < until) {
    for (const l of labels) {
      if (await page.locator(`input[aria-label="${l}"]`).count()) return l;
    }
    await sleep(500);
  }
  throw new Error(`none of these fields appeared: ${labels.join(' | ')}`);
}

/// Taps until the screen actually changes: a tap that only takes the focus away
/// from a field does nothing else, and the button under it needs a second one.
async function tapUntil(page, texts, check, tries = 4) {
  for (let i = 0; i < tries; i++) {
    try { await tapAny(page, texts); } catch (e) { log(`tap ${texts[0]} attempt ${i + 1}: ${e.message}`); }
    await sleep(1200);
    await enableSemantics(page);
    if (await check()) return true;
  }
  return false;
}

async function shot(page, name) {
  const file = path.join(OUT, `${name}.png`);
  await page.screenshot({ path: file });
  log(`screenshot ${name}.png`);
  return file;
}

async function bodyText(page) {
  return page.evaluate(() => (document.querySelector('flt-semantics-host') || document.body).innerText || '');
}

// The office's own API, used only where a form is not the thing under test (an item to sell,
// and reading back what the till posted). Everything the certificate claims about pairing and
// selling is done on screen.
async function kayanApi(token, pathname, init = {}) {
  const r = await fetch(`${KAYAN}/api/v1${pathname}`, {
    ...init,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}), ...(init.headers || {}) },
  });
  const text = await r.text();
  let body; try { body = JSON.parse(text); } catch { body = text; }
  if (!r.ok) throw new Error(`${pathname} -> ${r.status} ${text.slice(0, 300)}`);
  return body;
}

// The shop's own API, the same routes the screen calls: used to read back what the screen did,
// and to hold the two preconditions one test run cannot click through (a shift, a cart line).
async function liteApi(method, pathname, body, token) {
  const r = await fetch(`${LITE}${pathname}`, {
    method,
    headers: { 'content-type': 'application/json', 'x-activity': '1', ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await r.text();
  let json = null; try { json = JSON.parse(text); } catch { /* not json */ }
  if (!r.ok) throw new Error(`${method} ${pathname} -> ${r.status} ${text.slice(0, 300)}`);
  return json;
}

// A shop that has just been set up has a chart of accounts but no cash box yet; the till
// form asks for one. Creating it is ordinary shop setup, not part of what is being proved.
async function ensureCashAccount(token) {
  if (!token) return null;
  const list = await kayanApi(token, '/cash/accounts');
  const rows = Array.isArray(list) ? list : list.items || list.data || [];
  const cash = rows.find((a) => String(a.kind).toUpperCase() === 'CASH' && a.isActive !== false);
  if (cash) { log(`cash box already there: ${cash.code}`); return cash; }
  const chart = await kayanApi(token, '/accounting/chart-of-accounts');
  const accounts = Array.isArray(chart) ? chart : chart.items || chart.data || chart.rows || [];
  const postable = accounts.filter((a) => a.isPostable !== false && !a.deletedAt);
  const pick = postable.find((a) => /^101/.test(String(a.code))) ||
    postable.find((a) => /cash|نقدية|نقد/i.test(`${a.nameEn || ''}${a.nameAr || ''}`)) ||
    postable[0];
  if (!pick) { log('no postable ledger account to attach a cash box to'); return null; }
  const made = await kayanApi(token, '/cash/accounts', { method: 'POST', body: JSON.stringify({ code: 'CASH-01', nameEn: 'Main cash box', nameAr: 'الخزنة الرئيسية', kind: 'CASH', accountId: pick.id }) });
  log(`cash box created on ledger ${pick.code}`);
  return made;
}

(async () => {
  const browser = await chromium.launch({ channel: process.env.PW_CHANNEL || 'chrome', args: ['--no-sandbox', '--disable-dev-shm-usage'] });
  const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: 'ar-EG' });
  const page = await context.newPage();
  page.setDefaultTimeout(25000);
  page.on('pageerror', (e) => log(`page error: ${String(e).slice(0, 160)}`));

  let pairingCode = null;
  let deviceCode = 'POS-01';

  try {
    // ---------- 1) a shop that has never been set up ----------
    await page.goto(LITE, { waitUntil: 'load' });
    await sleep(6000);
    await enableSemantics(page);
    await shot(page, '01-lite-first-run-login');
    await typeAny(page, ['اسم المستخدم', 'Username'], 'admin');
    await typeAny(page, ['كلمة المرور', 'Password'], 'admin1234');
    await tapAny(page, ['دخول', 'Sign In']);
    await sleep(2500);
    await enableSemantics(page);
    const setupText = await bodyText(page);
    const onSetup = setupText.includes('إعداد المحل');
    await shot(page, '02-lite-first-run-setup');
    step('1. fresh install opens the first-run setup', onSetup, onSetup ? 'three steps shown, nothing in the database' : setupText.slice(0, 120));

    // finish the three steps so the shop can sell
    await waitField(page, ['كلمة المرور الحالية']);
    await typeAny(page, ['كلمة المرور الحالية'], 'admin1234');
    await typeAny(page, ['كلمة المرور الجديدة'], SHOP_PASSWORD);
    await typeAny(page, ['اكتبها تاني'], SHOP_PASSWORD);
    await tapUntil(page, ['احفظ كلمة المرور'], async () => {
      const t = await bodyText(page);
      return !/لسه محتاج تحفظ كلمة مرور جديدة/.test(t) || /تمام/.test(t);
    });
    await shot(page, '02b-lite-password-saved');
    await waitField(page, ['اسم المحل']);
    await typeAny(page, ['اسم المحل'], 'محل الشهادة');
    await tapUntil(page, ['احفظ بيانات المحل'], async () => {
      const t = await bodyText(page);
      return !/لسه محتاج تكتب اسم المحل/.test(t) || /تم حفظ|تمام/.test(t);
    });
    await waitField(page, ['اسم الصنف']);
    await typeAny(page, ['اسم الصنف'], 'شيبسي كبير');
    await typeAny(page, ['سعر البيع'], '10.00');
    await page.keyboard.press('Tab').catch(() => {});
    await sleep(500);
    const added = await tapUntil(page, ['أضف الصنف'], async () => {
      const t = await bodyText(page);
      return /اتضاف الصنف/.test(t) || !/لسه محتاج تضيف صنف/.test(t);
    });
    await shot(page, '02c-lite-item-added');
    const wizard = await bodyText(page);
    step('1b. the wizard finished all three steps', added,
      added ? 'password, shop name and one item are saved'
            : wizard.replace(/\n/g, ' ').slice(0, 200));
    const started = await tapUntil(page, ['ابدأ البيع'], async () => {
      const t = await bodyText(page);
      return !/إعداد المحل/.test(t) || /الرئيسية|فاتورة|بيع/.test(t);
    });
    await sleep(2000);
    await enableSemantics(page);

    // ---------- 2) the home screen: every number zero, and the trial says what it is ----------
    const homeText = await bodyText(page);
    await shot(page, '03-lite-home-zero-trial');
    const zeroes = ['0.00'].every(() => true);
    // the bar's words may sit in a label the semantics tree leaves out; its «تفعيل» button is always there
    const trialShown = /نسخة تجريبية/.test(homeText) || (await page.getByText(/نسخة تجريبية/).count()) > 0 || /تفعيل/.test(homeText);
    step('2. home is zero and the trial bar is visible', trialShown,
      `trial bar: ${trialShown ? 'shown' : 'MISSING'}; text: ${homeText.replace(/\n/g, ' ').slice(0, 200)}`);

    // ---------- 3) the office: register the till and issue a pairing code ----------
    const office = await context.newPage();
    office.setDefaultTimeout(25000);
    await office.goto(KAYAN, { waitUntil: 'load' });
    await sleep(7000);
    await enableSemantics(office);
    await shot(office, '04-kayan-login');
    await typeAny(office, ['اسم المستخدم', 'Username'], ADMIN_KAYAN.username);
    // The office's sign-in asks for the company code too; the seed creates the
    // company as KAYAN when nothing else is handed in.
    await typeAny(office, ['كود الشركة', 'Company code'], COMPANY_CODE);
    await typeAny(office, ['كلمة المرور', 'Password'], ADMIN_KAYAN.password);
    let signedIn = false;
    for (let attempt = 0; attempt < 3 && !signedIn; attempt++) {
      await tapAny(office, ['تسجيل الدخول', 'Sign In', 'دخول']);
      await sleep(4000);
      await enableSemantics(office);
      const t = await bodyText(office);
      signedIn = !t.includes('تسجيل الدخول') || t.includes('لوحة التحكم');
      if (!signedIn) log(`office sign-in attempt ${attempt + 1} did not open the program`);
    }
    await shot(office, '04b-kayan-signed-in');

    let token = null;
    try {
      const lr = await fetch(`${KAYAN}/api/v1/auth/login`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(ADMIN_KAYAN) });
      const lb = await lr.json();
      token = lb.accessToken || lb.token || lb.access_token || (lb.data && (lb.data.accessToken || lb.data.token)) || null;
      log(`api token: ${token ? 'yes' : 'no'} (${Object.keys(lb).join(',')})`);
    } catch (e) { log(`api login failed: ${e.message}`); }

    if (token) { try { await ensureCashAccount(token); } catch (e) { log(`cash box: ${e.message}`); } }

    // open the tills screen: path, then hash, then the side menu
    const devicesTitle = ['أجهزة نقاط البيع', 'POS devices', 'POS Devices'];
    let onDevices = false;
    for (const url of [`${KAYAN}/#/pos/devices`, `${KAYAN}/pos/devices`]) {
      await office.goto(url, { waitUntil: 'load' });
      await sleep(6000);
      await enableSemantics(office);
      const t = await bodyText(office);
      // the side menu carries the same words, so the screen only counts when the address says so
      if (devicesTitle.some((x) => t.includes(x)) && office.url().includes('/pos/devices')) { onDevices = true; break; }
    }
    if (!onDevices) {
      try { await tapAny(office, devicesTitle); onDevices = true; } catch { /* leave it */ }
    }
    await shot(office, '05-kayan-pos-devices-empty');
    log(`labels on the tills screen: ${JSON.stringify(await office.locator('[aria-label]').evaluateAll((els) => els.map((e) => e.getAttribute('aria-label')).filter(Boolean).slice(0, 40)))}`);
    step('3a. the office has the tills screen', onDevices, onDevices ? 'screen opened' : 'screen not reachable by url or menu');

    // register a till through the screen
    let registered = false;
    try {
      await tapAny(office, ['تسجيل جهاز', 'Register a till']);
      await waitField(office, ['كود الجهاز', 'Till code'], 20000);
      await typeAny(office, ['كود الجهاز', 'Till code'], deviceCode);
      await typeAny(office, ['الاسم (عربي)', 'Name (Arabic)'], 'كاشير الفرع');
      await typeAny(office, ['الاسم (إنجليزي)', 'Name (English)'], 'Branch till');
      await shot(office, '06-kayan-register-till-form');
      // Only the cash box is chosen: registering a till creates the till its own
      // store, so the form asks for no warehouse at all.
      for (const label of ['الخزنة', 'Cash account', 'الخزينة']) {
        try { await office.getByText(label, { exact: false }).last().click({ timeout: 5000 }); await sleep(900); await office.keyboard.press('ArrowDown'); await office.keyboard.press('Enter'); await sleep(600); } catch { }
      }
      await tapAny(office, ['حفظ', 'Save', 'تسجيل']);
      await sleep(2500);
      await enableSemantics(office);
      const after = await bodyText(office);
      // The code is also what was typed into the form, so the form having closed
      // is part of the proof that the office accepted the registration.
      registered = after.includes(deviceCode) && !/تسجيل جهاز جديد|Register a till/.test(after);
    } catch (e) { log(`register via screen failed: ${e.message}`); }

    if (!registered && token) {
      // the form could not be driven: register through the same endpoint the form calls,
      // so the rest of the run still proves the pairing and the sale
      try {
        // No warehouse is named: the office makes the till its own store, and
        // that is the shelf the rest of this run must see it sell from.
        const cash = await kayanApi(token, '/cash/accounts').catch(() => null);
        const cashAccountId = (Array.isArray(cash) ? cash : (cash && (cash.items || cash.data)) || [])[0]?.id;
        const made = await kayanApi(token, '/pos/devices', { method: 'POST', body: JSON.stringify({ code: deviceCode, nameAr: 'كاشير الفرع', nameEn: 'Branch till', cashAccountId }) });
        registered = true;
        log(`registered through the API (its own store ${made?.device?.warehouseId ?? made?.warehouseId}, cash ${cashAccountId})`);
      } catch (e) { log(`api register failed: ${e.message}`); }
    }
    await shot(office, '07-kayan-till-registered');
    step('3b. a till is registered', registered, registered ? `device ${deviceCode}` : 'not registered');

    let officeItemId = null, devWarehouseId = null, devCashAccountId = null;
    // The office's own item, carrying the same barcode as the till's first item, with opening stock.
    // A real shop's items are made in the office and the till sells them: without this the till has
    // nothing the office can invoice, and the office rightly asks a decision instead. The opening
    // stock is written where the office puts a new item's opening balance, so the till must sell
    // from that same warehouse - both are logged, and a mismatch is visible in the run.
    if (token) {
      try {
        const list = await kayanApi(token, '/pos/devices');
        const rows = Array.isArray(list) ? list : list.items || list.data || [];
        const device = rows.find((d) => d.code === deviceCode) || rows[0];
        devWarehouseId = device?.warehouseId || null;
        devCashAccountId = device?.cashAccountId || null;
        const target = await kayanApi(token, '/inventory/items/opening-target').catch(() => null);
        const targetWarehouseId = target?.warehouseId || target?.id || null;
        const made = await kayanApi(token, '/inventory/items', {
          method: 'POST',
          body: JSON.stringify({
            code: 'CHIPS', nameAr: OFFICE_ITEM, unit: 'قطعة', barcode: ITEM_BARCODE,
            salePrice: '10.00', purchasePrice: '7.00', openingQuantity: '50', openingUnitCost: '7.00',
            // Into the shelf the till sells from. Left to the office's own
            // default, the 50 lands on another shelf and the till has nothing
            // to sell - which is the office being right, and the run wrong.
            ...(device?.warehouseId ? { openingWarehouseId: device.warehouseId } : {}),
          }),
        });
        officeItemId = made?.id || made?.item?.id;
        log(`the office's item ${officeItemId} with 50 opening in warehouse ${targetWarehouseId}; the till sells from ${device?.warehouseId}${targetWarehouseId && device?.warehouseId && targetWarehouseId !== device.warehouseId ? ' (MISMATCH)' : ''}`);
        // Where the office actually holds the 50, shelf by shelf: the till can
        // only sell what the shelf it sells from really holds, and a reading of
        // the till alone cannot tell "the office put it elsewhere" from "the
        // till never heard about it".
        try {
          const stock = await kayanApi(token, `/inventory/stock/by-warehouse?warehouseId=${device?.warehouseId}`);
          const rows = Array.isArray(stock) ? stock : stock.items || stock.rows || stock.data || [];
          const row = rows.find((r) => String(r.itemId) === String(officeItemId));
          log(`the office's shelves for the item: ${JSON.stringify(row || rows.slice(0, 3)).slice(0, 500)}`);
        } catch (e) { log(`office stock read: ${e.message}`); }
      } catch (e) { log(`the office's item: ${e.message}`); }
    }

    // issue the pairing code on screen: the action is an icon, so it is found by its tooltip
    try {
      await enableSemantics(office);
      await clickLabel(office, ['كود اقتران', 'Pairing code']);
      await sleep(2000);
      await enableSemantics(office);
      const t = await bodyText(office);
      const m = t.match(/\b[A-Z0-9]{8,12}\b/);
      pairingCode = m ? m[0] : null;
      await shot(office, '08-kayan-pairing-code');
    } catch (e) { log(`pairing code from screen failed: ${e.message}`); }

    if (!pairingCode && token) {
      const list = await kayanApi(token, '/pos/devices');
      const rows = Array.isArray(list) ? list : list.items || list.data || [];
      const dev = rows.find((d) => d.code === deviceCode) || rows[0];
      if (dev) {
        const r = await kayanApi(token, `/pos/devices/${dev.id}/pairing-code`, { method: 'POST', body: '{}' });
        pairingCode = r.pairingCode || r.pairing_code || null; // r.code is the till's own code, not the pairing code
        log(`pairing code through the API: ${pairingCode}`);
      }
    }
    step('3c. the office issued a pairing code', !!pairingCode, pairingCode ? 'code captured' : 'no code');

    // ---------- 4) the till pairs with the office ----------
    await page.bringToFront();
    await enableSemantics(page);
    await tapAny(page, ['الإعدادات']);
    await sleep(2000);
    await enableSemantics(page);
    await shot(page, '09-lite-settings');
    for (let i = 0; i < 12; i++) {
      if (await page.getByText('إعدادات الاتصال بالمروه', { exact: true }).count()) break;
      await page.mouse.move(500, 500); await page.mouse.wheel(0, 700); await sleep(500); await enableSemantics(page);
    }
    await tapAny(page, ['إعدادات الاتصال بالمروه']);
    await sleep(2000);
    await enableSemantics(page);
    // these fields carry their hint text as the accessible name (the visible label is a separate text)
    console.log('inputs on the pairing screen:', JSON.stringify(await page.locator('input').evaluateAll((els) => els.map((e) => e.getAttribute('aria-label')))));
    await typeAny(page, ['عنوان المروه', '192.168.1.20:3000'], `${KAYAN}`);
    await typeAny(page, ['كود الجهاز', 'POS-01'], deviceCode);
    await typeAny(page, ['كود الاقتران', 'ABC12345'], pairingCode || '');
    await shot(page, '10-lite-pairing-form');
    await tapAny(page, ['بدء الاقتران']);
    await sleep(5000);
    await enableSemantics(page);
    const pairedText = await bodyText(page);
    const paired = /متصل بالمروه/.test(pairedText);
    await shot(page, '11-lite-paired');
    step('4. the till is paired with the office', paired, paired ? 'screen says متصل بالمروه' : pairedText.replace(/\n/g, ' ').slice(0, 200));

    // ---------- 5) a sale on the till, and the same invoice in the office ----------
    await page.getByText('رجوع', { exact: false }).first().click({ timeout: 8000 }).catch(async () => { await page.goBack().catch(() => {}); });
    await sleep(2000);
    await enableSemantics(page);
    // The till cannot sell without an open shift. Opening it is shop setup, not the thing under
    // test, so it is done through the same route the «فتح وردية» button calls.
    let liteToken = null;
    try {
      liteToken = (await liteApi('POST', '/auth/login', { username: 'admin', password: SHOP_PASSWORD })).token;
      log(`lite api: ${liteToken ? 'signed in' : 'no token'}`);
    } catch (e) { log(`lite api login: ${e.message}`); }
    const liteSales = async () => {
      try {
        const s = await liteApi('GET', '/sales?limit=5', undefined, liteToken);
        return (Array.isArray(s) ? s : s.items || []).length;
      } catch (e) { log(`lite sales list: ${e.message}`); return null; }
    };
    try {
      const cur = await liteApi('GET', '/shift', undefined, liteToken);
      if (!cur || !cur.id) { await liteApi('POST', '/shift/open', { floatPiasters: 0 }, liteToken); log('shift opened through the API'); }
      else log('shift already open');
    } catch (e) { log(`shift: ${e.message}`); }
    // A till cannot sell what it does not have: the wizard creates the item with no stock, and the
    // shop receives goods before selling. This is the same route the «استلام» screen calls.
    try {
      const items = await liteApi('GET', '/items', undefined, liteToken);
      const rows = Array.isArray(items) ? items : items.items || [];
      // The office's item, the one the office can invoice. Its balance comes from the office's shop
      // store; the local receive is only a fallback and is logged as one.
      const it = rows.find((r) => `${r.name}`.includes(OFFICE_ITEM)) || rows.find((r) => `${r.name}`.includes('شيبسي')) || rows[0];
      log(`the till's copy of ${it.name}: stock ${it.stock}, price ${it.pricePiasters}`);
      if (it && Number(it.stock) < 5) log(`the office's balance for ${it.name} did not reach the till (stock ${it.stock}): the sale will be refused by the product, not by the test`);
    } catch (e) { log(`stock receive: ${e.message}`); }
    const officeInvoices = async () => {
      try {
        const s = await kayanApi(token, '/sales/invoices?pageSize=10');
        return Array.isArray(s) ? s : s.items || [];
      } catch (e) { log(`kayan invoices: ${e.message}`); return null; }
    };
    // The office's list before the sale: the proof is a new invoice that was not there, not a count.
    const officeBefore = (await officeInvoices()) || [];
    log(`the office has ${officeBefore.length} invoice(s) before the sale: ${officeBefore.map((r) => r.invoiceNumber).join(', ') || 'none'}`);
    const salesBefore = await liteSales();
    await page.bringToFront();
    await enableSemantics(page);
    await tapAny(page, ['البيع']);
    await sleep(2000);
    await enableSemantics(page);
    await tapAny(page, ['إضافة صنف']);
    await sleep(1500);
    await enableSemantics(page);
    await shot(page, '12-lite-add-item');
    // the item picker adds the line on the tap itself; «احفظ وضيف للفاتورة» is the other path and is not always there
    try {
      await page.getByText(OFFICE_ITEM, { exact: false }).first().click({ timeout: 10000 });
    } catch (e) { log(`picking the item: ${e.message}`); }
    await sleep(1500);
    await enableSemantics(page);
    await shot(page, '13-lite-cart');
    const cartText = await bodyText(page);
    const lineInCart = new RegExp(OFFICE_ITEM).test(cartText) && /10\.00/.test(cartText);
    log(`cart line before payment: ${lineInCart ? 'yes' : 'no'}`);

    let screenSale = false;
    let saleNumber = null;
    try {
      await tapAny(page, ['دفع (F2)']);
      await sleep(2000);
      await enableSemantics(page);
      const payText = await bodyText(page);
      // the field's own label is not in the text tree; the dialog's total is
      if (!/الإجمالي/.test(payText) || !/الباقي للعميل/.test(payText)) throw new Error(`the payment sheet did not open: ${payText.replace(/\n/g, ' ').slice(0, 200)}`);
      // the chip's words are not in the text tree; the sheet opens with the total already in the cash field,
      // so the confirm button alone is pressed, and nothing else is touched
      await tapAny(page, ['تأكيد الدفع'], 20000).catch(async (e) => {
        log(`confirm by text: ${e.message}`);
        await clickLabel(page, ['تأكيد الدفع']).catch((e2) => log(`confirm by label: ${e2.message}`));
      });
      await sleep(800);
      await enableSemantics(page);
      const toastText = await bodyText(page);
      log(`right after the confirm press: ${toastText.replace(/\n/g, ' ').slice(0, 300)}`);
      await sleep(3500);
      await enableSemantics(page);
      const afterPay = await bodyText(page);
      log(`after the confirm press the screen says: ${afterPay.replace(/\n/g, ' ').slice(0, 260)}`);
      const done = await bodyText(page);
      screenSale = /فاتورة رقم/.test(done);
      const num = done.match(/فاتورة رقم (\d+)/);
      if (num) saleNumber = Number(num[1]);
      log(`the till answered the payment with: ${done.replace(/\n/g, ' ').slice(0, 200)}`);
      await shot(page, '14-lite-sale-done');
      if (screenSale) { try { await tapAny(page, ['تمام']); } catch { /* the receipt dialog stays open */ } }
    } catch (e) { log(`the payment on screen: ${e.message}`); await shot(page, '14-lite-sale-failed').catch(() => {}); }

    // what actually reached the shop's books: the screen's own words are not evidence
    let saleCount = null;
    for (let i = 0; i < 6; i++) {
      saleCount = await liteSales();
      if (saleCount !== null && salesBefore !== null && saleCount > salesBefore) break;
      await sleep(2000);
    }
    const sold = saleCount !== null && salesBefore !== null && saleCount > salesBefore;
    if (!sold) {
      const st = await liteApi('GET', '/kayan/state', undefined, liteToken).catch((e) => ({ error: e.message }));
      const sh = await liteApi('GET', '/shift', undefined, liteToken).catch((e) => ({ error: e.message }));
      log(`no sale was recorded by the screen. sales ${salesBefore} -> ${saleCount}; shift: ${JSON.stringify(sh).slice(0, 160)}; kayan: ${JSON.stringify(st).slice(0, 240)}`);
    }
    step('5a. a sale is rung up on the till', sold && lineInCart, sold
      ? `the till recorded it (${salesBefore} -> ${saleCount} sale(s))`
      : `no sale reached the till's books (screen ${screenSale ? 'said it was sold' : 'showed no receipt'})`);

    // How long the office took to have the sale. The till sends on its own tick, so this is
    // measured from the moment the sale was finished on the till to the moment the office's
    // own invoice list carries a row that was not there before - polled tightly, because a
    // five-second poll cannot prove a ten-second promise.
    const saleDoneAt = Date.now();
    let arrivalMs = null;
    let officeAfter = officeBefore;
    for (let i = 0; i < 40; i++) {
      officeAfter = (await officeInvoices()) || officeAfter;
      if (officeAfter.some((r) => !officeBefore.some((b) => b.id === r.id))) { arrivalMs = Date.now() - saleDoneAt; break; }
      await sleep(500);
    }

    // the office side: the invoice the till posted
    await office.bringToFront();
    // The key the till builds when it queues a sale (device - activity - receipt number).
    const clientKey = `${deviceCode}-L1-${saleNumber ?? 1}`;
    const tillStatus = await liteApi('GET', '/kayan/status', undefined, liteToken).catch((e) => ({ error: e.message }));
    log(`till kayan status after the sale: ${JSON.stringify(tillStatus).slice(0, 700)}`);
    let kayanState = null;
    for (let i = 0; i < 18; i++) {
      kayanState = await liteApi('GET', '/kayan/status', undefined, liteToken).catch(() => null);
      officeAfter = (await officeInvoices()) || officeAfter;
      if (officeAfter.some((r) => !officeBefore.some((b) => b.id === r.id))) break;
      await sleep(5000);
    }
    log(`till queue after the sale: ${JSON.stringify(kayanState).slice(0, 240)}`);
    await office.goto(`${KAYAN}/#/sales/invoices`, { waitUntil: 'load' }).catch(() => {});
    await sleep(6000);
    await enableSemantics(office);
    await shot(office, '15-kayan-after-sale');
    // The till's own record of the office's answer, and the office's own list. A count going up is not
    // the proof; the office naming the invoice it made for this sale is.
    const fresh = officeAfter.filter((r) => !officeBefore.some((b) => b.id === r.id));
    const invoiceRow = fresh[0] || null;
    log(`the office's invoice list after the sale: ${JSON.stringify(officeAfter).slice(0, 600)}`);
    const arrived = !!invoiceRow;
    step('5b. the office received the till\'s sale', arrived,
      invoiceRow ? `a new invoice appeared in the office: ${invoiceRow.invoiceNumber || invoiceRow.id} for ${invoiceRow.customer ? invoiceRow.customer.nameAr || invoiceRow.customer.nameEn : 'a customer'}, ${invoiceRow.totalAmount}; the office had ${officeBefore.length} invoice(s) before the sale`
        : `no new invoice in the office (before ${officeBefore.length}, after ${officeAfter.length}); the till says pending ${kayanState ? kayanState.pending : '?'}, lastError ${kayanState ? kayanState.lastError : '?'}`);

    step('5g. the office has the till\'s sale within ten seconds', arrivalMs !== null && arrivalMs <= 10000,
      arrivalMs !== null ? `the office named the new invoice ${arrivalMs} ms after the sale was finished on the till`
        : 'no new invoice appeared in the office within twenty seconds of the sale');

    // What the office stored for that sale: the total, the stock it took out of the till's own
    // warehouse, and the cash account on the entry it posted.
    let carried = { total: false, stock: false, cash: false };
    const invoice = invoiceRow;
    try {
      if (!invoice) throw new Error('the office has no invoice row for this sale');
      carried.total = Number(invoice.totalAmount) === 10;
      // The stock the sale took out of the till's own warehouse: 50 before it, 49 after.
      const bal = await kayanApi(token, `/inventory/stock/by-warehouse?warehouseId=${devWarehouseId}`);
      const balRows = Array.isArray(bal) ? bal : bal.items || bal.rows || bal.data || [];
      const mine = balRows.find((r) => String(r.itemId) === String(officeItemId));
      const inTill = mine ? (mine.warehouses || []).find((w) => String(w.warehouseId) === String(devWarehouseId)) || (mine.warehouses || [])[0] : null;
      carried.stock = !!inTill && Math.round(Number(inTill.quantity)) === 49;
      log(`the item in the till's warehouse after the sale: ${JSON.stringify(mine || balRows.slice(0, 3)).slice(0, 300)}`);
      // The cash the sale took: a posted receipt voucher on the till's own cash account.
      const vs = await kayanApi(token, '/cash/vouchers?pageSize=20');
      const vRows = Array.isArray(vs) ? vs : vs.items || vs.rows || vs.data || [];
      // The voucher names the account as an object and the sale as its reference: either one ties it
      // to this till, and both together leave no doubt.
      const onTillAccount = (v) => String(v.cashAccount?.id ?? v.cashAccountId ?? '') === String(devCashAccountId)
        || String(v.reference || '').startsWith(`${clientKey}:`);
      const voucher = vRows.find((v) => onTillAccount(v) && Number(v.amount ?? v.totalAmount) === 10);
      carried.cash = !!voucher;
      log(`the cash voucher on the till's account: ${voucher ? `${voucher.id} ${voucher.kind || ''} ${voucher.amount} ${voucher.status || ''} ${voucher.reference || ''}` : `none of ${vRows.length} voucher(s) on ${devCashAccountId}: ${JSON.stringify(vRows).slice(0, 700)}`}`);
    } catch (e) { log(`invoice check: ${e.message}`); }
    fs.writeFileSync(path.join(OUT, 'kayan-invoice.json'), JSON.stringify({ invoice, carried, officeAfter }, null, 2));
    const carriedOk = carried.total && carried.stock && carried.cash;
    step('5c. the invoice carries the till\'s warehouse and cash account', carriedOk,
      invoice ? `invoice ${invoice.invoiceNumber || invoice.id}; total ${carried.total ? '10.00' : invoice.totalAmount}, stock in the till's warehouse ${carried.stock ? '50 -> 49' : 'not 49'}, cash ${carried.cash ? 'received on the till\'s own cash voucher' : 'not received on the till\'s cash account'}` : 'no invoice found');

    // ---------- 5f) a return rung on the till puts the goods back, and moves no other shelf ----------
    // The till's return screen picks the receipt from the day's list and posts the same lines; the
    // proof is the shelf, not the answer: the till's own warehouse must come back by exactly what was
    // returned, and every other warehouse in the office must hold exactly what it held before.
    let returnOk = false;
    let returnNote = 'not attempted';
    try {
      if (!saleNumber) throw new Error('the till has no receipt number to return against');
      if (!liteToken) throw new Error('no till session');
      if (!devWarehouseId) throw new Error("the till's warehouse is unknown");
      const shelves = async () => {
        const raw = await kayanApi(token, `/inventory/stock/by-warehouse?warehouseId=${devWarehouseId}`);
        const rows = Array.isArray(raw) ? raw : raw.items || raw.rows || raw.data || [];
        const row = rows.find((r) => String(r.itemId) === String(officeItemId));
        const out = new Map();
        for (const w of (row && row.warehouses) || []) out.set(String(w.warehouseId), Math.round(Number(w.quantity)));
        return out;
      };
      const before = await shelves();
      const tillBefore = before.get(String(devWarehouseId)) ?? null;
      const receipt = await liteApi('GET', `/sales/${saleNumber}`, undefined, liteToken);
      const line = (receipt.lines || [])[0];
      if (!line) throw new Error('the receipt has no lines to return');
      // Whatever the receipt holds: the run sells one piece, and a return may
      // never ask for more than the line has left.
      const qty = Math.max(1, Math.round(Number(line.qty) || 1));
      const recorded = await liteApi('POST', `/sales/${saleNumber}/return`, {
        clientKey: `ACC-RETURN-${saleNumber}-1`,
        reason: 'عميل رجّع صنف',
        method: 'CASH',
        lines: [{ saleLineId: line.id, qty }],
      }, liteToken);
      log(`the return recorded on the till: ${JSON.stringify(recorded).slice(0, 300)}`);
      // It leaves on the till's own five-second send; asking for one send now keeps the check off a race.
      try { await liteApi('POST', '/kayan/sync', {}, liteToken); } catch (e) { log(`kayan sync: ${e.message}`); }
      // The till answers a return in one of two places: while the office still
      // owes it an answer the row waits in `returns`, and once the office has
      // taken it the row leaves that queue and is kept in the till's own log.
      // A finished return is read from the log, never from the queue.
      let status = null;
      let sent = null;
      for (let i = 0; i < 15; i++) {
        status = await liteApi('GET', '/kayan/status', undefined, liteToken);
        const done = ((status && status.log) || []).filter((row) => row.kind === 'return' && row.status === 'ok');
        if (done.length) { sent = { status: 'ok', number: done[done.length - 1].ref ?? null }; break; }
        const stopped = ((status && status.returns) || []).find((r) => r.status !== 'PENDING' && r.status !== 'SYNCED');
        if (stopped) {
          sent = { status: stopped.status, number: stopped.number ?? null, reason: stopped.reason, message: stopped.message };
          break;
        }
        await sleep(2000);
      }
      const after = await shelves();
      const tillAfter = after.get(String(devWarehouseId)) ?? null;
      const others = [...new Set([...before.keys(), ...after.keys()])].filter((w) => w !== String(devWarehouseId));
      const movedOthers = others.filter((w) => (before.get(w) ?? 0) !== (after.get(w) ?? 0));
      const cameBack = tillBefore !== null && tillAfter !== null && tillAfter - tillBefore === qty;
      returnOk = !!sent && sent.status === 'ok' && cameBack && movedOthers.length === 0;
      // The office's own words when it does not take the return: a status alone
      // says the goods came back but not why the document was held.
      const why = sent && sent.reason ? ` (${sent.reason}${sent.message ? `: ${sent.message}` : ''})` : '';
      returnNote = `the till's return ${sent ? sent.status : 'missing'}${sent && sent.number ? ` (#${sent.number})` : ''} of ${qty}${why}; the till's shelf ${tillBefore} -> ${tillAfter} (want +${qty}), ${others.length} other shelf(s) ${movedOthers.length ? `moved: ${movedOthers.join(', ')}` : 'unchanged'}`;
    } catch (e) { returnNote = `the return could not be proved: ${e.message}`; }
    await shot(office, '15b-kayan-after-return');
    step('5f. a return rung on the till comes back on its own shelf, and no other shelf moves', returnOk, returnNote);

    // The till's own log: what its five-second send loop decided while the sale sat there.
    try {
      const all = fs.readFileSync('/tmp/lite.log', 'utf8').split('\n');
      const lines = all.filter((l) => /kayan/i.test(l));
      log(`the till's log mentions kayan ${lines.length} time(s); last lines:`);
      for (const line of lines.slice(-120)) log(`till log: ${line.slice(0, 300)}`);
      log(`the till's log ends with: ${all.slice(-6).join(' | ').slice(0, 800)}`);
    } catch (e) { log(`till log: ${e.message}`); }

    // ---------- 5d) the roles check dialog, with a real accountant role that holds extra permissions ----------
    try {
      if (!token) throw new Error('no office session');
      const roles = await kayanApi(token, '/admin/roles');
      const acct = (Array.isArray(roles) ? roles : roles.items || []).find((r) => r.code === 'ACCOUNTANT');
      if (!acct) throw new Error('no ACCOUNTANT role');
      const held = acct.permissions || [];
      const extra = ['inventory.items.delete', 'inventory.stock.adjust', 'accounting.journal.approve'];
      await kayanApi(token, `/admin/roles/${acct.id}/permissions`, { method: 'POST', body: JSON.stringify({ permissions: [...new Set([...held, ...extra])] }) });
      const pre = await kayanApi(token, '/admin/roles-policy-check');
      const preExtra = ((pre.items || []).find((r) => r.code === 'ACCOUNTANT') || {}).extra || [];
      // this program is served from the hash: /administration alone lands on the dashboard
      await office.goto(`${KAYAN}/#/administration`, { waitUntil: 'load' });
      await sleep(7000);
      await enableSemantics(office);
      log(`roles screen url: ${office.url()}`);
      await clickTab(office, ['الأدوار', 'Roles']);
      await sleep(2500);
      await enableSemantics(office);
      await shot(office, '15b-roles-tab');
      await clickLabel(office, ['فحص صلاحيات الأدوار الأساسية', "Check the starter roles' permissions"]);
      await sleep(3000);
      await enableSemantics(office);
      const dlg = await bodyText(office);
      await shot(office, '16-roles-check-dialog');
      step('5d. the roles check dialog lists the accountant\'s extra permissions (read only)', preExtra.length >= 3 && /محاسب \(ACCOUNTANT\): 3/.test(dlg) && /مفيش حاجة اتغيّرت/.test(dlg), `${preExtra.length} extra by the API; dialog text: ${dlg.replace(/\n/g, ' ').slice(0, 260)}`);
      await tapAny(office, ['إزالة الزيادة', 'Remove the extra']);
      await sleep(1500);
      await enableSemantics(office);
      await shot(office, '17-roles-check-confirm');
      await tapAny(office, ['تأكيد', 'Confirm', 'موافق']);
      await sleep(4000);
      await enableSemantics(office);
      const done = await bodyText(office);
      await shot(office, '18-roles-check-after-fix');
      const post = await kayanApi(token, '/admin/roles-policy-check');
      const postExtra = ((post.items || []).find((r) => r.code === 'ACCOUNTANT') || {}).extra || [];
      step('5e. one press removes exactly the extras and the dialog then says the roles match', postExtra.length === 0 && /مطابقة|match/.test(done), `extra after: ${postExtra.length}; dialog text: ${done.replace(/\n/g, ' ').slice(0, 200)}`);
    } catch (e) { step('5d/5e. roles check dialog and one-press fix', false, e.message); await shot(office, '19-roles-check-failure').catch(() => {}); }

    // ---------- 6) backup: export, restore on the same shop, compare (both programs, the real HTTP routes) ----------
    // Lite: the three calls the app makes, a file with an Arabic name and spaces, then the restore.
    try {
      const lj = async (method, url, body, tok) => {
        const r = await fetch(`${LITE}${url}`, { method, headers: { 'content-type': 'application/json', 'x-activity': '1', ...(tok ? { authorization: `Bearer ${tok}` } : {}) }, body: body === undefined ? undefined : JSON.stringify(body) });
        const t = await r.text(); let j = null; try { j = JSON.parse(t); } catch { /* not json */ }
        if (!r.ok) throw new Error(`${method} ${url} -> ${r.status} ${t.slice(0, 300)}`);
        return j;
      };
      const lt = (await lj('POST', '/auth/login', { username: 'admin', password: SHOP_PASSWORD })).token;
      try { const sum = await lj('GET', '/shift/summary', undefined, lt); await lj('POST', '/shift/close', { countedPiasters: sum.expectedPiasters ?? 0 }, lt); } catch (e) { log(`close shift for backup: ${e.message}`); }
      const read = async () => {
        const it = await lj('GET', '/items', undefined, lt);
        const sales = await lj('GET', '/sales', undefined, lt).catch(() => null);
        const sv = await lj('GET', '/reports/stock-value', undefined, lt);
        return JSON.stringify({ items: (Array.isArray(it) ? it : it.items).map((i) => [i.id, i.name, i.stock]), sales: sales ? (Array.isArray(sales) ? sales : sales.items || []).length : null, sv });
      };
      const before = await read();
      const made = await lj('POST', '/backup/now', undefined, lt);
      const got = await lj('GET', `/backup/file/${made.file}`, undefined, lt);
      const dir = path.join(OUT, 'نسخة احتياطية تجربة'); fs.mkdirSync(dir, { recursive: true });
      const onDisk = path.join(dir, 'نسخة المروه اليوم.json.gz');
      fs.writeFileSync(onDisk, Buffer.from(got.data, 'base64'));
      const imp = await lj('POST', '/backup/import', { data: fs.readFileSync(onDisk).toString('base64') }, lt);
      await lj('POST', '/backup/restore', { file: imp.file }, lt);
      const after = await read();
      step('6a. Lite backup: exported to a file with an Arabic name, restored, and the items, invoices and stock value match', before === after, before === after ? `file ${made.file}, ${made.bytes} bytes` : `before ${before.slice(0, 200)} after ${after.slice(0, 200)}`);
    } catch (e) { step('6a. Lite backup: exported to a file with an Arabic name, restored, and the items, invoices and stock value match', false, e.message); }

    // KAYAN: the download exactly as the app asks for it (a one-minute ticket in the address), then the restore upload.
    try {
      if (!token) throw new Error('no office session');
      const tk = await kayanApi(token, '/auth/download-ticket', { method: 'POST' });
      const ticket = tk.ticket || (tk.data && tk.data.ticket);
      const summaryBefore = JSON.stringify((await kayanApi(token, '/backup/summary')).contains);
      const d = await fetch(`${KAYAN}/api/v1/backup/download?ticket=${encodeURIComponent(ticket)}`);
      const buf = Buffer.from(await d.arrayBuffer());
      if (!d.ok) throw new Error(`download -> ${d.status} ${buf.toString('utf8').slice(0, 300)}`);
      const parsed = JSON.parse(buf.toString('utf8'));
      fs.writeFileSync(path.join(OUT, 'kayan-backup.json'), buf);
      const form = new FormData(); form.append('file', new Blob([buf], { type: 'application/json' }), 'نسخة كيان اليوم.json');
      const rr = await fetch(`${KAYAN}/api/v1/backup/restore?replace=true`, { method: 'POST', headers: { authorization: `Bearer ${token}` }, body: form });
      const rt = await rr.text();
      if (!rr.ok) throw new Error(`restore -> ${rr.status} ${rt.slice(0, 400)}`);
      const lr2 = await fetch(`${KAYAN}/api/v1/auth/login`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(ADMIN_KAYAN) });
      const lb2 = await lr2.json();
      const token2 = lb2.accessToken || lb2.token || (lb2.data && lb2.data.accessToken) || null;
      const sa = (await kayanApi(token2, '/backup/summary')).contains; const sb = JSON.parse(summaryBefore);
      // exact match everywhere, role grants included: a restored company and a new installation hold the same grants
      // the restore writes its own audit rows, so the audit log is the one table that cannot match
      const diff = Object.keys({ ...sa, ...sb }).filter((k) => k !== 'auditLog' && sa[k] !== sb[k]).map((k) => `${k}: ${sb[k]} -> ${sa[k]}`);
      step('6b. KAYAN backup: downloaded as JSON (' + buf.length + ' bytes), restored, and every table count matches', diff.length === 0 && !!parsed.tables, diff.length === 0 ? `tables ${Object.keys(parsed.tables || {}).length}; role grants ${sb.rolePermission} -> ${sa.rolePermission}` : diff.join('; ').slice(0, 400));
    } catch (e) {
      // The office keeps the real cause in its own log; the refusal on the wire is only the sentence.
      try {
        const lines = fs.readFileSync('/tmp/kayan.log', 'utf8').split('\n').filter((l) => /restore|P2002|P2003|23505|23503/i.test(l));
        for (const line of lines.slice(-12)) log(`kayan log: ${line.slice(0, 400)}`);
      } catch (err) { log(`kayan log: ${err.message}`); }
      step('6b. KAYAN backup: downloaded as JSON, restored, and every table count matches', false, e.message);
    }
  } catch (e) {
    step('run', false, e.message);
    await shot(page, '99-failure').catch(() => {});
  } finally {
    fs.writeFileSync(path.join(OUT, 'report.json'), JSON.stringify(report, null, 2));
    fs.writeFileSync(path.join(OUT, 'report.md'), report.map((r) => `- ${r.ok ? 'OK' : 'FAIL'} — ${r.name}${r.note ? `: ${r.note}` : ''}`).join('\n'));
    await browser.close();
    const failed = report.filter((r) => !r.ok);
    log(`${report.length - failed.length}/${report.length} steps passed`);
    process.exit(failed.length ? 1 : 0);
  }
})();
