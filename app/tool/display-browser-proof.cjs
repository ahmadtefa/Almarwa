// Run against the web client served by a seeded Almarwa Lite installation.
// Proves the customer display page (`/display`) actually opens in a browser that has
// no account and no activity header - the TV or tablet in front of the customer - and
// photographs it at phone and laptop sizes with a real cart on it.
//
// Install playwright-core in a scratch directory and supply PLAYWRIGHT_MODULE if it is
// outside normal Node resolution. This test reads only; it pushes a cart to the screen
// and never posts a sale.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || 'playwright-core');

const base = (process.env.PROOF_URL || 'http://localhost:3100').replace(/\/+$/, '');
const output = process.env.PROOF_OUTPUT || 'proof';
const username = process.env.PROOF_USER;
const password = process.env.PROOF_PASS;
assert(username && password, 'Set credentials for the isolated, seeded test shop.');
fs.mkdirSync(output, { recursive: true });

const shopName = 'محل المروة';
const cart = {
  shopName,
  lines: 2,
  totalPiasters: 10300,
  items: [
    {name: 'زيت عافية ٨٠٠ مل', qty: '1', totalPiasters: 6500},
    {name: 'لبن جهينة كامل الدسم ١ لتر', qty: '1', totalPiasters: 3800},
  ],
};

async function api(pathname, {method = 'GET', token, activity, body} = {}) {
  const headers = {'content-type': 'application/json'};
  if (token) headers.authorization = `Bearer ${token}`;
  if (activity) headers['x-activity'] = String(activity);
  const r = await fetch(`${base}${pathname}`, {method, headers, body: body ? JSON.stringify(body) : undefined});
  const text = await r.text();
  let data = null;
  try { data = JSON.parse(text); } catch { data = {raw: text.slice(0, 400)}; }
  return {status: r.status, data};
}

(async () => {
  // ── the cashier side: sign in, pick the shop's activity, push a cart ────────
  const login = await api('/auth/login', {method: 'POST', body: {username, password}});
  assert(login.status < 300 && login.data.token, `login answered ${login.status}`);
  const token = login.data.token;

  const activities = await api('/activities', {token});
  assert(activities.status === 200, `activities answered ${activities.status}`);
  const activity = (activities.data.activities ?? [])[0];
  assert(activity && activity.id, 'the seeded shop has no activity');

  const pushed = await api('/display/live', {method: 'POST', token, activity: activity.id, body: cart});
  assert(pushed.status < 300, `the display push answered ${pushed.status}`);
  const key = String(pushed.data.key ?? '');
  assert(/^[0-9a-f]{32}$/.test(key), `the push returned no key: ${JSON.stringify(pushed.data)}`);
  console.log(`ok  display key ${key} for activity ${activity.id}`);

  // العنوان القصير اللي بيتكتب على التلفزيون: لازم يودّي على نفس الشاشة بالمفتاح.
  const short = String(pushed.data.short ?? '');
  assert(/^\/tv\/[2-9a-z]{6}$/.test(short), `the push returned no short address: ${JSON.stringify(pushed.data)}`);
  console.log(`ok  short address ${short} for activity ${activity.id}`);

  const url = `${base}/display?k=${key}`;
  const shortUrl = `${base}${short}`;
  // ── the screen itself: no cookies, no token, no activity header ─────────────
  const browser = await chromium.launch({channel: 'chrome', args: ['--no-sandbox']});
  try {
    for (const [width, height] of [[390, 844], [1366, 768]]) {
      const page = await browser.newPage({viewport: {width, height}, deviceScaleFactor: 1});
      page.setDefaultTimeout(20000);
      // القصير الأول: بيودّي على صفحة العرض بالمفتاح، والعنوان النهائي بعد التحويل هو المفتاح
      const jumped = await page.goto(shortUrl);
      assert(jumped && jumped.status() === 200, `the short address answered ${jumped && jumped.status()}`);
      assert(page.url().includes(`k=${key}`), `the short address did not reach the keyed screen: ${page.url()}`);
      const response = await page.goto(url);
      assert(response && response.status() === 200, `the screen answered ${response && response.status()}`);

      // A 400 from the activity interceptor arrives as JSON text on a blank page: the
      // bug this test exists for. The screen must paint the cart instead.
      const body = await page.locator('body').innerText();
      assert(!body.includes('"statusCode"'), `the screen returned JSON: ${body.slice(0, 300)}`);
      await page.getByText('65.00', {exact: false}).first().waitFor();
      await page.getByText('زيت عافية', {exact: false}).first().waitFor();
      await page.getByText(shopName, {exact: false}).first().waitFor();

      const shot = path.join(output, `after-${width}-display.png`);
      await page.screenshot({path: shot});
      console.log(`SHOT after-${width}-display: ${shot} at ${width}x${height}`);
      await page.close();
    }
  } finally {
    await browser.close();
  }
})().catch(error => {console.error(error); process.exitCode = 1;});
