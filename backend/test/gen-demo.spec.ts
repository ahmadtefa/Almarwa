import { Test } from '@nestjs/testing';
import request from 'supertest';
import { writeFileSync } from 'node:fs';
import { gzipSync } from 'node:zlib';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { BackupService } from '../src/backup/backup.service';

// Generates the demo backup file (run only with GEN_DEMO=/path/out.json.gz).
const out = process.env.GEN_DEMO;
(out ? describe : describe.skip)('demo data backup', () => {
  it('builds realistic Egyptian shop data', async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    const app = m.createNestApplication(); await app.init();
    const db = app.get(PrismaService); const h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","PartyEntry","Expense","ExpenseCategory","Party","Shift","ItemUnit","ItemImage","Item","Category","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
    const tok = async (u: string, p: string) => (await request(h).post('/auth/login').send({ username: u, password: p }).expect(201)).body.token;
    const A = (t: string) => ({ Authorization: `Bearer ${t}` });
    const owner = await tok('admin', 'admin1234');
    const post = (t: string, path: string, body: any) => request(h).post(path).set(A(t)).send(body);
    await request(h).put('/settings').set(A(owner)).send({ shopName: 'سوبر ماركت المروه (تجريبي)', shopAddress: 'شارع الجمهورية، ملوي، المنيا', shopPhone: '01001234567', receiptFooter: 'شكراً لزيارتكم - نسخة تجريبية' }).expect(200);
    for (const [u, n] of [['mona', 'منى السيد'], ['hassan', 'حسن عبد الله']]) {
      await post(owner, '/users', { username: u, password: 'cashier123', fullName: n, job: 'CASHIER' }).expect(201);
    }
    await db.user.updateMany({ data: { mustChangePassword: false } });
    const catNames = ['بقالة', 'مشروبات', 'ألبان وجبن', 'منظفات', 'حلويات وسناكس', 'خضار وفاكهة'];
    const cat: Record<string, number> = {};
    for (const c of catNames) cat[c] = (await post(owner, '/categories', { name: c }).expect(201)).body.id;
    // [name, category, price EGP, cost EGP, min stock, stock, weight?]
    const items: [string, string, number, number, number, number, boolean?][] = [
      ['سكر 1 كجم', 'بقالة', 32, 27, 20, 120], ['أرز مصري 1 كجم', 'بقالة', 28, 23, 20, 90], ['مكرونة الملكة 400 جم', 'بقالة', 11, 8.5, 30, 150],
      ['زيت عباد الشمس 800 مل', 'بقالة', 62, 54, 10, 48], ['شاي ليبتون 40 ظرف', 'بقالة', 42, 35, 15, 60], ['شاي العروسة 100 جم', 'بقالة', 19, 15.5, 15, 70],
      ['عدس أصفر 500 جم', 'بقالة', 24, 19, 10, 40], ['فول مدمس معلب', 'بقالة', 14, 11, 20, 80], ['دقيق 1 كجم', 'بقالة', 16, 12.5, 15, 55],
      ['ملح 700 جم', 'بقالة', 6, 4, 20, 100], ['صلصة طماطم 160 جم', 'بقالة', 7, 5, 20, 90], ['تونة 185 جم', 'بقالة', 38, 31, 12, 36],
      ['بيبسي 1 لتر', 'مشروبات', 14, 11, 24, 96], ['كوكاكولا 330 مل', 'مشروبات', 10, 7.5, 24, 120], ['مياه معدنية 1.5 لتر', 'مشروبات', 7, 4.5, 36, 200],
      ['عصير جهينة مانجو', 'مشروبات', 12, 9, 20, 72], ['شاي ثلج', 'مشروبات', 9, 6.5, 12, 4], ['لبن جهينة 1 لتر', 'ألبان وجبن', 36, 31, 12, 40],
      ['زبادي 105 جم', 'ألبان وجبن', 6, 4.2, 24, 80], ['جبنة مثلثات لافاش كيري', 'ألبان وجبن', 28, 23, 10, 30], ['جبنة رومي', 'ألبان وجبن', 240, 205, 2, 8.5, true],
      ['جبنة بيضاء', 'ألبان وجبن', 120, 98, 3, 14, true], ['بيض (طبق 30)', 'ألبان وجبن', 140, 122, 5, 18], ['صابون سائل 500 مل', 'منظفات', 45, 36, 8, 24],
      ['مسحوق غسيل 1 كجم', 'منظفات', 68, 56, 8, 30], ['كلور 1 لتر', 'منظفات', 22, 16, 10, 36], ['مناديل ورقية', 'منظفات', 18, 13, 20, 60],
      ['شيبسي', 'حلويات وسناكس', 5, 3.7, 40, 160], ['بسكويت أوريو', 'حلويات وسناكس', 9, 6.8, 30, 100], ['شوكولاتة جالاكسي', 'حلويات وسناكس', 25, 19, 15, 45],
      ['عصير بيمبو', 'حلويات وسناكس', 3, 2, 30, 3], ['طماطم', 'خضار وفاكهة', 18, 12, 5, 25, true], ['بطاطس', 'خضار وفاكهة', 20, 14, 5, 40, true],
      ['موز', 'خضار وفاكهة', 40, 30, 3, 12, true], ['ليمون', 'خضار وفاكهة', 30, 20, 2, 9, true],
    ];
    const id: Record<string, number> = {}; const price: Record<string, number> = {};
    let bc = 6221000000000;
    for (const [n, c, pr, co, mn, st, w] of items) {
      const code = String(bc++ + 1); // simple fake barcodes, unique
      const r = await post(owner, '/items', { name: n, barcode: w ? undefined : code, pricePiasters: Math.round(pr * 100), costPiasters: Math.round(co * 100), categoryId: cat[c], minStock: w ? mn * 1000 : mn, unitType: w ? 'WEIGHT' : 'PIECE' });
      expect(r.status).toBe(201); id[n] = r.body.id; price[n] = pr;
      await post(owner, '/stock/receive', { itemId: r.body.id, qty: (w ? st * 1000 : st) + (n === 'شاي ثلج' || n === 'عصير بيمبو' ? 0 : 300) }).expect(201);
    }
    // customers / suppliers
    const cust: number[] = []; const sup: number[] = [];
    for (const [n, ph] of [['أم أحمد', '01011112222'], ['الحاج محمود', '01099998888'], ['مطعم النيل', '01234567890'], ['أستاذ سمير', '01122334455'], ['مدرسة الأمل', '0882345678']])
      cust.push((await post(owner, '/parties', { name: n, phone: ph, kind: 'CUSTOMER' }).expect(201)).body.id);
    for (const [n, ph] of [['شركة النور للتوزيع', '01555556666'], ['مخزن الفتح للبقالة', '01277778888'], ['أبو علي للخضار', '01066667777']])
      sup.push((await post(owner, '/parties', { name: n, phone: ph, kind: 'SUPPLIER' }).expect(201)).body.id);
    const ec: Record<string, number> = {};
    for (const n of ['كهرباء', 'إيجار', 'مرتبات', 'نقل', 'صيانة', 'متنوعة']) await post(owner, '/expenses/categories', { name: n });
    for (const c of (await request(h).get('/expenses/categories').set(A(owner))).body) ec[c.name] = c.id;
    // 12 trading days: a shift per day, a mix of cash / card / credit sales
    const names = Object.keys(id);
    let seed = 7; const rnd = () => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff;
    const mona = await tok('mona', 'cashier123'); const hassan = await tok('hassan', 'cashier123');
    const now = Date.now();
    for (let d = 12; d >= 0; d--) {
      const t = d % 4 === 0 ? owner : d % 2 ? mona : hassan;
      await post(t, '/shift/open', { floatPiasters: 50000 }).expect(201);
      const n = 6 + Math.floor(rnd() * 6);
      let cash = 0;
      for (let k = 0; k < n; k++) {
        const lines: any[] = []; let tot = 0;
        for (let j = 0, m = 1 + Math.floor(rnd() * 4); j < m; j++) {
          const nm = names[Math.floor(rnd() * names.length)];
          if (nm === 'شاي ثلج' || nm === 'عصير بيمبو' || lines.some(l => l.itemId === id[nm])) continue;
          const w = items.find(i => i[0] === nm)![6];
          const qty = w ? 250 * (1 + Math.floor(rnd() * 4)) : 1 + Math.floor(rnd() * 3);
          lines.push({ itemId: id[nm], qty }); tot += Math.round(price[nm] * 100 * (w ? qty / 1000 : qty));
        }
        if (!lines.length) continue;
        const mode = rnd();
        const body: any = { lines };
        if (mode < 0.65) { body.cashPiasters = tot + (rnd() < 0.4 ? 500 : 0); cash += tot; }
        else if (mode < 0.9) body.cardPiasters = tot;
        else if (t !== owner) { body.cashPiasters = tot; cash += tot; }
        else { body.cashPiasters = 0; body.partyId = cust[Math.floor(rnd() * 3)]; }
        const r = await post(t, '/sales', body); expect(r.status).toBe(201);
      }
      await post(t, '/shift/close', { countedPiasters: 50000 + cash }).expect(201);
      const shift = (await db.shift.findFirst({ orderBy: { id: 'desc' } }))!;
      const shift_ms = d * 86400000;
      const base = new Date(now - shift_ms); base.setHours(9, 0, 0, 0);
      await db.shift.update({ where: { id: shift.id }, data: { openedAt: base, closedAt: new Date(base.getTime() + 12 * 3600000) } });
      const sales = await db.sale.findMany({ where: { shiftId: shift.id }, orderBy: { id: 'asc' } });
      for (let i = 0; i < sales.length; i++) await db.sale.update({ where: { id: sales[i].id }, data: { at: new Date(base.getTime() + (i + 1) * 3300000 * 0.9) } });
    }
    // a few payments, purchases on account and expenses (shift closed: not from the drawer)
    for (const c of cust) { const r = await post(owner, `/parties/${c}/entry`, { kind: 'PAYMENT', amountPiasters: 2000, note: 'دفعة من الحساب' }); if (r.status === 201) break; }
    await post(owner, `/parties/${sup[0]}/entry`, { kind: 'PURCHASE', amountPiasters: 450000, note: 'فاتورة بضاعة شهرية' }).expect(201);
    await post(owner, `/parties/${sup[1]}/entry`, { kind: 'PURCHASE', amountPiasters: 275000, note: 'بقالة' }).expect(201);
    await post(owner, `/parties/${sup[0]}/entry`, { kind: 'PAYMENT', amountPiasters: 200000, note: 'دفعة تحت الحساب' }).expect(201);
    const day = (ago: number) => new Date(now - ago * 86400000).toISOString().slice(0, 10);
    for (const [c, a, note, ago] of [['كهرباء', 85000, 'فاتورة الكهرباء', 9], ['إيجار', 400000, 'إيجار المحل', 8], ['مرتبات', 300000, 'مرتب منى', 5], ['نقل', 15000, 'نقل بضاعة', 3], ['متنوعة', 6500, 'أكياس وورق', 1]] as const)
      await post(owner, '/expenses', { categoryId: ec[c], amountPiasters: a, note, date: day(ago) }).expect(201);
    const snap = await app.get(BackupService).snapshot();
    const keep = snap.data.Setting.filter((s: any) => !['licenseState', 'trialStart'].includes(s.key));
    snap.data.Setting = keep;
    writeFileSync(out!, gzipSync(Buffer.from(JSON.stringify(snap))));
    console.log(JSON.stringify(Object.fromEntries(Object.entries(snap.data).map(([k, v]) => [k, (v as any[]).length]))));
    await app.close();
  }, 120_000);
});
