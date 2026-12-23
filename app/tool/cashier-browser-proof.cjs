// Run against the web client served by a seeded Almarwa Lite installation.
// Install playwright-core in a scratch directory and supply PLAYWRIGHT_MODULE
// if it is outside normal Node resolution. This test adds draft lines only.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || 'playwright-core');

const base = process.env.PROOF_URL || 'http://localhost:3100';
const output = process.env.PROOF_OUTPUT || 'proof';
const before = process.env.PROOF_BEFORE === '1';
const variant = before ? 'before' : 'after';
const item = process.env.PROOF_ITEM || 'زيت عافية ٨٠٠ مل';
const username = process.env.PROOF_USER;
const password = process.env.PROOF_PASS;
assert(username && password, 'Set credentials for the isolated, seeded test shop.');
fs.mkdirSync(output, { recursive: true });

async function shot(page, suffix) {
  await page.mouse.move(1, 1);
  await page.screenshot({ path: path.join(output, `${variant}-${suffix}.png`) });
}

// Flutter's semantic textbox can be a proxy before the canvas field is focused.
// Tap the painted field, then type into the real active editor.
async function typeIntoField(page, name, value) {
  const field = page.getByRole('textbox', { name, exact: true });
  const editor = page.locator('input:focus, textarea:focus');
  // The painted box is what the mouse hits, and Flutter moves it while the quick-switch tiles load.
  // Try the middle, then off-centre (the reveal eye sits inside the same box), and re-measure each time.
  for (const share of [0.5, 0.3, 0.7]) {
    const box = await field.boundingBox();
    assert(box && box.width && box.height, `Could not locate the login field: ${name}`);
    await page.mouse.click(box.x + box.width * share, box.y + box.height / 2);
    try { await editor.waitFor({state: 'attached', timeout: 3000}); } catch { continue; }
    // Real key events, not insertText: Flutter's web engine updates the field's own model from
    // what the keyboard sends, and a bare insertText can leave the DOM holding text Flutter never
    // saw - which is how a filled-looking field submitted empty.
    await page.keyboard.type(value, {delay: 25});
    if (await editor.inputValue() === value) return;
    await shot(page, `type-miss-${name.replace(/\s+/g, '-')}`);
    await page.keyboard.press('Control+A');
    await page.keyboard.press('Backspace');
  }
  assert.fail(`Browser did not enter the ${name} field.`);
}

// Flutter keeps its own copy of what a field holds, and a click that lands a few pixels off (the
// reveal eye sits inside the password box) can type into the wrong editor while the DOM still shows
// the text. So the whole sign-in is retried once from a fresh page when the submitted body is not
// what was typed: that is the only place the truth is visible.
async function loginOnce(page) {
  await page.goto(base);
  await page.locator('flt-semantics-placeholder').first().evaluate(el => el.click());
  await typeIntoField(page, 'اسم المستخدم', username);
  await typeIntoField(page, 'كلمة المرور', password);
  const [response] = await Promise.all([
    page.waitForResponse((r) => new URL(r.url()).pathname === '/auth/login' && r.request().method() === 'POST', {timeout: 8000}),
    page.getByRole('button', {name: 'دخول', exact: true}).click(),
  ]);
  return {response, submitted: response.request().postDataJSON()};
}

async function login(page) {
  let attempt = await loginOnce(page);
  for (let i = 0; i < 2 && (attempt.submitted?.username !== username || attempt.submitted?.password !== password); i++) {
    await shot(page, `login-miss-${i}`);
    console.log(`retry  the sign-in form submitted the wrong values (attempt ${i + 1})`);
    attempt = await loginOnce(page);
  }
  const {response, submitted} = attempt;
  assert(submitted?.username === username, 'Flutter did not submit the seeded username.');
  assert(submitted?.password === password, 'Flutter did not submit the seeded password.');
  assert(response.ok(), `Server refused the credentials recorded by the seed (HTTP ${response.status()}).`);
  const session = await response.json();
  assert(session.token && session.mustChangePassword !== true, 'Seed did not leave a usable owner login.');
  await page.getByRole('button', {name: 'بيع جديد', exact: true}).click();
}

async function addQuickProduct(page) {
  await page.getByRole('button', {name: new RegExp(item)}).first().click();
  await page.getByRole('button', {name: /فاتورة 1.*•/}).waitFor();
}

(async () => {
  const browser = await chromium.launch({ channel: 'chrome', args: ['--no-sandbox'] });
  try {
    for (const [width, height] of [[390, 844], [1366, 768]]) {
      const phone = width === 390;
      const page = await browser.newPage({viewport: {width, height}, deviceScaleFactor: 1, hasTouch: phone, isMobile: phone});
      page.setDefaultTimeout(15000);
      try {
        await login(page);
        if (phone && !before) {
          await page.getByRole('button', {name: 'الأصناف', exact: true}).click();
          const product = page.getByRole('button', {name: new RegExp(item)}).first();
          await product.waitFor();
          const box = await product.boundingBox();
          assert(box && box.x >= 0 && box.x + box.width <= width && box.width > width * .9, `item bounds: ${JSON.stringify(box)}`);
          await product.click();
          await shot(page, '390-products');
          await page.getByRole('button', {name: /الفاتورة \(1\)/}).click();
          await page.getByRole('button', {name: 'دفع', exact: true}).waitFor();
          await page.getByRole('button', {name: 'حذف الصنف', exact: true}).waitFor();
        } else {
          await addQuickProduct(page);
        }
        await shot(page, `${width}-invoice`);
      } catch (error) {
        await shot(page, `${width}-debug`);
        console.error((await page.locator('body').ariaSnapshot()).replaceAll(username, '[test user]').replaceAll(password, '[test password]').slice(0, 4000));
        throw error;
      } finally { await page.close(); }
    }
  } finally { await browser.close(); }
})().catch(error => {console.error(error); process.exitCode = 1;});
