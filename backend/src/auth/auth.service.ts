import { kayanBadgeHash } from '../kayan/kayan-map';
import { Injectable, OnModuleInit } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as bcrypt from 'bcryptjs';
import { PrismaService } from '../prisma.service';
import { LicenseService } from '../license/license.service';
import { createHash, randomInt } from 'node:crypto';
import { fail } from '../common/errors';
import { Role, Job, JOB_PERMS, ROLE_PERMS, TICKABLE, permsOf } from './permissions';
import { audit } from '../common/audit';
import { addSession, endSessions, newSessionId } from './sessions';
import { normalizeName, tidyName, latinDigits } from '../common/names';

import { AttemptLimiter } from './attempt-limiter';

export const MIN_PASSWORD = 10;
/**
 * Passwords a stranger guesses first. The shipped one is on the list on purpose: a shop that
 * "changes" the default to the same string must not look protected.
 */
const WEAK_PASSWORDS = [
  'admin1234', 'admin12345', '1234567890', '12345678', '123456789', 'password', 'password1',
  'qwerty12345', 'almarwa123', 'almarwa2024', 'almarwa2025', 'almarwa2026', '1111111111', '0000000000',
];
const oneRepeat = (p: string) => /^(.)\1+$/.test(p);

@Injectable()
export class AuthService implements OnModuleInit {
  constructor(private db: PrismaService, private jwt: JwtService, private lic: LicenseService) {}

  /** First run: create the owner. Password comes from env or must be changed at first login. */
  async onModuleInit() {
    if ((await this.db.user.count()) === 0) {
      await this.db.user.create({ data: {
        username: 'admin', fullName: 'صاحب المحل', role: 'OWNER',
        passwordHash: await bcrypt.hash(process.env.INITIAL_ADMIN_PASSWORD ?? 'admin1234', 10) } });
    }
  }

  /** The user a typed name means: compared after normalisation, so «أحمد» finds «احمد» and old names with capitals still work. */
  private async findByName(name: string | null | undefined) {
    const n = normalizeName(name);
    if (!n) return null;
    return (await this.db.user.findMany()).find(u => normalizeName(u.username) === n) ?? null;
  }

  /** Password sign-in: 5 wrong tries for one name from one device lock that pair for 5 minutes; one device trying many names is capped too. */
  private loginByName = new AttemptLimiter(5, 5 * 60_000);
  private loginByIp = new AttemptLimiter(20, 5 * 60_000);
  /** Per account, whatever the address: 10 wrong tries from anywhere lock that name for a quarter of an hour. */
  private loginByAccount = new AttemptLimiter(10, 15 * 60_000, 15 * 60_000);
  /** Approving a return at the till: 5 wrong tries for one approver name lock that name for 5 minutes. */
  private approverFails = new AttemptLimiter(5, 5 * 60_000);
  /** PIN and card tries are counted per account too, not only per address. */
  private pinByUser = new AttemptLimiter(5, 5 * 60_000);
  private cardByCode = new AttemptLimiter(5, 5 * 60_000);

  async login(username: string, password: string, ip = 'local') {
    const pair = `${ip}|${normalizeName(username)}`;
    const account = normalizeName(username);
    if (this.loginByName.lockedFor(pair) || this.loginByIp.lockedFor(ip) || (account && this.loginByAccount.lockedFor(account)))
      fail('محاولات كتير غلط.', 'استنى 5 دقايق وجرّب تاني، أو اطلب من صاحب المحل يعيد ضبط كلمة المرور.', 429);
    const u = await this.findByName(username);
    if (!u || !u.active || !(await bcrypt.compare(password ?? '', u.passwordHash))) {
      this.loginByName.fail(pair); this.loginByIp.fail(ip);
      if (account) this.loginByAccount.fail(account);
      await audit(this.db, { action: 'login_fail', userName: (username ?? '').trim() || '—', detail: 'محاولة دخول بكلمة مرور غلط' });
      fail('اسم المستخدم أو كلمة المرور غير صحيحة.', 'راجع الكتابة وتأكد إن زر الحروف الكبيرة مقفول، أو اطلب من صاحب المحل يعيد ضبط كلمة المرور.', 401);
    }
    this.loginByName.clear(pair);
    if (account) this.loginByAccount.clear(account);
    return { token: await this.signIn(u), role: u.role, perms: permsOf(u), name: u.fullName, mustChangePassword: u.mustChangePassword };
  }

  /** Passwords are kept exactly as typed (spaces and Arabic included): no trim, no normalising. Only too short, or nothing but spaces, is refused. */
  private checkPassword(p: string | undefined, label: string, username?: string) {
    if (typeof p !== 'string') fail(`${label} قصيرة.`, `اكتب ${MIN_PASSWORD} حروف أو أرقام على الأقل.`);
    if (!p.trim()) fail(`${label} كلها مسافات.`, 'اكتب حروف أو أرقام، المسافات لوحدها مش كلمة مرور.');
    const low = p.trim().toLowerCase();
    // The shipped password first: a shop that "changes" it to itself is still on the default, and the
    // message has to say that rather than talk about length.
    if (low === String(process.env.INITIAL_ADMIN_PASSWORD ?? 'admin1234').trim().toLowerCase())
      fail(`${label} هي الافتراضية اللي جاية مع البرنامج.`, 'اختار كلمة مرور جديدة فعلاً، مش نفس الافتراضية.');
    if (p.length < MIN_PASSWORD) fail(`${label} قصيرة.`, `اكتب ${MIN_PASSWORD} حروف أو أرقام على الأقل.`);
    if (WEAK_PASSWORDS.includes(low) || oneRepeat(low))
      fail(`${label} سهلة التخمين.`, 'اختار كلمة مرور مش شائعة ومش حرف واحد مكرر.');
    if (username && low === normalizeName(username))
      fail(`${label} هي نفسها اسم الدخول.`, 'اختار كلمة مرور مختلفة عن اسم الدخول.');
  }

  /** Turns the screen's choice (job + ticks, or the old plain type) into what is stored. */
  private access(b: { role?: string; job?: string; perms?: string[] }, cur?: { role: string; job: string | null }) {
    const jobs = Object.keys(JOB_PERMS);
    let role = b.role ?? cur?.role ?? 'CASHIER', job: string | null = cur?.job ?? null;
    if (b.job !== undefined) {
      if (b.job === 'OWNER') { role = 'OWNER'; job = null; }
      else if (jobs.includes(b.job)) { job = b.job; role = b.job === 'CASHIER' ? 'CASHIER' : 'MANAGER'; }
      else fail('الوظيفة غير صحيحة.', 'اختار كاشير أو محاسب أو مدير أو أمين مخزن.');
    } else if (b.role !== undefined) {
      if (!['OWNER', 'MANAGER', 'CASHIER'].includes(b.role)) fail('نوع المستخدم غير صحيح.', 'اختار مالك أو مدير أو كاشير.');
      job = null;
    }
    const base: readonly string[] = role === 'OWNER' ? [] : job ? JOB_PERMS[job as Job] : ROLE_PERMS[role as Role];
    let perms: string | null = null;
    if (role !== 'OWNER' && b.perms !== undefined) {
      if (!Array.isArray(b.perms) || b.perms.some(x => !(TICKABLE as readonly string[]).includes(x)))
        fail('صلاحية غير معروفة.', 'اختار من القائمة الظاهرة في الشاشة فقط.');
      const set = TICKABLE.filter(x => b.perms!.includes(x));
      // same as the ready-made set = nothing stored, so later changes to the job's set still apply
      perms = set.length === base.length && set.every(x => base.includes(x)) ? null : set.join(',');
    } else if (role !== 'OWNER' && b.job === undefined && b.role === undefined && cur) {
      perms = undefined as any; // unchanged
    }
    // The owner's rule: a cashier never sees cost or profit, so the tick is refused for a cashier
    // account instead of being stored and hidden. A manager keeps it.
    if (role === 'CASHIER' && typeof perms === 'string' && perms.split(',').includes('cost'))
      fail('التكلفة مش متاحة لحساب كاشير.', 'شيل علامة «يشوف التكلفة والربح» من الحساب، أو خلّي نوعه مدير. لم يتغير شيء.');
    return { role: role as Role, job, perms };
  }

  async createUser(username: string, password: string, fullName: string, role: Role = 'CASHIER', job?: string, perms?: string[], pinIn?: string) {
    const acc = this.access({ role: job ? undefined : role, job, perms });
    username = tidyName(username); fullName = (fullName ?? '').trim();
    if (!username || !fullName) fail('الاسم أو اسم الدخول فاضي.', 'اكتب الاسم الكامل واسم الدخول.');
    password = password ?? '';
    const seats = (await this.lic.status()).seats;
    if ((await this.db.user.count({ where: { active: true } })) >= seats)
      fail(`وصلت للحد الأقصى: ${seats} مستخدم.`, 'عطّل مستخدم قديم الأول أو اطلب ترخيص أكبر.');
    const pin = latinDigits(String(pinIn ?? '').trim());
    if (pin !== '' && !/^\d{4,8}$/.test(pin)) fail('الـ PIN غير صحيح.', 'اكتب من 4 لـ 8 أرقام من غير حروف، أو سيب الخانة فاضية.');
    this.checkPassword(password, 'كلمة المرور', username);
    if (await this.findByName(username))
      fail('اسم المستخدم ده موجود قبل كده (الأسماء بتتقارن من غير فرق بين أ وا وى وي، ولا حروف كبيرة وصغيرة، ولا مسافات زيادة).', 'اختار اسم تاني.');
    const made = await this.db.user.create({ data: { username, fullName, role: acc.role, job: acc.job, perms: acc.perms, passwordHash: await bcrypt.hash(password, 10), ...(pin !== '' ? { pinHash: await bcrypt.hash(pin, 10) } : {}) },
      select: { id: true, username: true, role: true, job: true, fullName: true } });
    await audit(this.db, { action: 'user_create', detail: `إضافة المستخدم «${fullName}» (${username})` });
    return made;
  }

  listUsers() {
    return this.db.user.findMany({ orderBy: { id: 'asc' }, select: { id: true, username: true, fullName: true, role: true, job: true, perms: true, active: true, mustChangePassword: true, badgeSetAt: true, badgeHash: true, pinHash: true, seesCompanyData: true } })
      .then(r => r.map(({ badgeHash, pinHash, perms, ...u }) => ({ ...u, hasBadge: !!badgeHash, hasPin: !!pinHash, perms: permsOf({ role: u.role, job: u.job, perms }) })));
  }

  /** The login screen's quick-switch tiles: only users the owner gave a PIN. Nothing sensitive in here. */
  switchUsers() {
    // The login screen draws one tile per account that has a PIN, by name only: an unauthenticated
    // caller cannot tell which tile belongs to the owner, and the endpoint answers only while the shop
    // is off the default password (see the guard's first-run lockdown).
    return this.db.user.findMany({ where: { active: true, pinHash: { not: null } }, orderBy: { fullName: 'asc' }, select: { id: true, fullName: true } });
  }

  async updateUser(actorId: number, id: number, b: { fullName?: string; role?: Role; job?: string; perms?: string[]; active?: boolean; password?: string; pin?: string; seesCompanyData?: boolean }) {
    const u = await this.db.user.findUnique({ where: { id } });
    if (!u) fail('المستخدم مش موجود.', 'اختار مستخدم من القائمة.', 404);
    const data: any = {};
    if (b.fullName !== undefined) { if (!b.fullName.trim()) fail('الاسم فاضي.', 'اكتب الاسم الكامل.'); data.fullName = b.fullName.trim(); }
    if (b.role !== undefined || b.job !== undefined || b.perms !== undefined) {
      const acc = this.access(b, u!);
      if (acc.role !== u!.role) data.role = acc.role;
      if (acc.job !== u!.job) data.job = acc.job;
      if (acc.perms !== (undefined as any)) data.perms = acc.perms;
      if (b.job !== undefined || b.role !== undefined) { if (b.perms === undefined) data.perms = null; }
    }
    if (b.active !== undefined) data.active = !!b.active;
    if (b.seesCompanyData !== undefined) {
      // The company's data is not the till's: letting one person look at it is
      // a decision for the owner or a manager, never for the cashier himself.
      const actor = await this.db.user.findUnique({ where: { id: actorId }, select: { role: true } });
      if (actor?.role !== 'OWNER' && actor?.role !== 'MANAGER') {
        fail('الصلاحية دي يفتحها المالك أو المدير.', 'الكاشير ما يقدرش يفتحها لنفسه.', 403);
      }
      data.seesCompanyData = b.seesCompanyData === true;
    }
    const losesOwner = (data.role && data.role !== 'OWNER' && u!.role === 'OWNER') || (data.active === false && u!.role === 'OWNER');
    if (losesOwner) {
      const others = await this.db.user.count({ where: { role: 'OWNER', active: true, id: { not: id } } });
      if (others === 0) fail('ده آخر مالك شغال في البرنامج.', 'مينفعش توقفه أو تغيّر نوعه. أضف مالك تاني الأول.');
    }
    if (id === actorId && data.active === false) fail('مينفعش توقف حسابك بنفسك.', 'اطلب من مالك تاني.');
    if (data.role && data.role !== 'CASHIER') data.badgeHash = null; // only cashiers use a login card
    if (data.active === true && !u!.active) {
      const seats = (await this.lic.status()).seats;
      if ((await this.db.user.count({ where: { active: true } })) >= seats) fail(`وصلت للحد الأقصى: ${seats} مستخدم.`, 'عطّل مستخدم تاني أو اطلب ترخيص أكبر.');
    }
    if (b.password !== undefined) {
      // كلمة سر حساب صاحب المحل مابتتغيّرش من حساب تاني: صاحب المحل نفسه بس
      if (u!.role === 'OWNER' && id !== actorId)
        fail('كلمة سر حساب صاحب المحل مابتتغيّرش من حساب تاني.', 'صاحب المحل بس هو اللي يغيّر كلمة سرّه من حسابه.');
      this.checkPassword(b.password, 'كلمة المرور', u.username);
      // the password the program ships with is known to anyone: it never becomes a shop's own password
      if (b.password === 'admin1234') fail('كلمة المرور دي هي الافتراضية اللي أي حد يعرفها.', 'اكتب كلمة مرور من عندك، مش admin1234.');
      data.passwordHash = await bcrypt.hash(b.password, 10);
      // صاحب المحل بيغيّر كلمة سرّه بنفسه: دي كلمة سر حقيقية، فالشبكة بتفتح ومش محتاج يغيّرها تاني.
      // تغيير كلمة سر حد تاني بيسيبه عليه علامة إنه هيغيّرها في أول دخول.
      data.mustChangePassword = id !== actorId;
    }
    if (b.pin !== undefined) {
      const pin = latinDigits(String(b.pin).trim());
      if (pin === '') data.pinHash = null;
      else if (!/^\d{4,8}$/.test(pin)) fail('الـ PIN غير صحيح.', 'اكتب من 4 لـ 8 أرقام من غير حروف، أو سيب الخانة فاضية علشان تشيله.');
      else data.pinHash = await bcrypt.hash(pin, 10);
    }
    await this.db.user.update({ where: { id }, data });
    if (b.password !== undefined) await endSessions(this.db, id, null); // whoever knew the old password is out
    await audit(this.db, { userId: actorId, action: 'user_update', detail: `تعديل المستخدم «${u!.fullName}» (${u!.username})` });
    return (await this.listUsers()).find(x => x.id === id);
  }

  // ---- cashier login card (barcode) ----
  private hashCode(code: string) { return createHash('sha256').update(`almarwa-card:${code}`).digest('hex'); }
  private cardFails = new Map<string, { n: number; until: number }>();
  private pinFails = new Map<string, { n: number; until: number }>();

  /** Quick-switch login: a user tile plus his PIN. Throttled like the card, and failures land in «سجل العمليات». */
  async switchLogin(userId: number, pin: string, ip = 'local') {
    const f = this.pinFails.get(ip);
    if (f && f.until > Date.now()) fail('محاولات كتير غلط.', 'استنى دقيقة وجرّب تاني، أو ادخل باسم المستخدم وكلمة المرور.', 429);
    if (Number.isInteger(userId) && this.pinByUser.lockedFor(String(userId)))
      fail('محاولات PIN كتير على الحساب ده.', 'استنى 5 دقايق، أو ادخل باسم المستخدم وكلمة المرور.', 429);
    const u = Number.isInteger(userId) ? await this.db.user.findUnique({ where: { id: userId } }) : null;
    const okPin = u?.pinHash ? await bcrypt.compare(latinDigits(String(pin ?? '').trim()), u.pinHash) : false;
    if (!u || !u.active || !okPin) {
      const prev = f && f.until <= Date.now() && f.until !== 0 ? 0 : (f?.n ?? 0);
      const n = prev + 1;
      this.pinFails.set(ip, n >= 5 ? { n: 0, until: Date.now() + 60_000 } : { n, until: 0 });
      if (Number.isInteger(userId)) this.pinByUser.fail(String(userId));
      await audit(this.db, { action: 'login_fail', userName: u?.fullName ?? '—', detail: 'محاولة دخول سريع بـ PIN غلط' });
      fail(u && !u.active ? 'الحساب موقوف.' : 'الـ PIN غلط.', 'جرّب تاني، أو ادخل باسم المستخدم وكلمة المرور، أو كلّم صاحب المحل يغيّر لك الـ PIN.', 401);
    }
    this.pinFails.delete(ip);
    if (Number.isInteger(userId)) this.pinByUser.clear(String(userId));
    // pin: true tells the guard this session came from the owner's PIN, so the forced password change does not apply
    return { token: await this.signIn(u, { pin: true }), role: u.role, perms: permsOf(u), name: u.fullName, mustChangePassword: false };
  }

  /** Owner assigns a card: a code typed or scanned from a card he printed, or one generated here (shown once). */
  async setBadge(id: number, code?: string) {
    const u = await this.db.user.findUnique({ where: { id } });
    if (!u) fail('المستخدم مش موجود.', 'اختار مستخدم من القائمة.', 404);
    if (u!.role !== 'CASHIER') fail('كارت الدخول للكاشير فقط.', 'المالك والمدير بيدخلوا باسم المستخدم وكلمة المرور.');
    let generated = false;
    if (code === undefined || code === null || String(code).trim() === '') {
      code = '99' + Array.from({ length: 10 }, () => randomInt(0, 10)).join(''); generated = true;
    }
    code = String(code).trim();
    if (!/^[A-Za-z0-9._-]{6,32}$/.test(code)) fail('كود الكارت غير صالح.', 'الكود من 6 لـ 32 حرف أو رقم (إنجليزي) بدون مسافات. امسح الكارت بالقارئ أو اكتبه صح.');
    if (await this.db.item.findFirst({ where: { barcode: code } })) fail('الكود ده نفس باركود صنف.', 'اختار كود تاني للكارت علشان ميتباعش كصنف.');
    const h = this.hashCode(code);
    const taken = await this.db.user.findUnique({ where: { badgeHash: h } });
    if (taken && taken.id !== id) fail(`الكود ده مستخدم لكاشير تاني (${taken.fullName}).`, 'استخدم كارت مختلف.');
    await this.db.user.update({ where: { id }, data: { badgeHash: h, badgeSetAt: new Date(), mustChangePassword: false } }); // a card cashier signs in with the card, not a password of his own
    await audit(this.db, { action: 'user_badge', detail: `إصدار كارت دخول للكاشير «${u!.fullName}»` });
    return { ok: true, ...(generated ? { code } : {}) };
  }
  async clearBadge(id: number) {
    const u = await this.db.user.findUnique({ where: { id }, select: { fullName: true } });
    await this.db.user.update({ where: { id }, data: { badgeHash: null, badgeSetAt: null } });
    await audit(this.db, { action: 'user_badge', detail: `إلغاء كارت الدخول بتاع «${u?.fullName ?? id}»` });
    return { ok: true };
  }
  /** قراءة الكود من غير تسجيل دخول: هل ده كارت كاشير؟ الاسم بيرجع عشان الشاشة تقول لمين الكارت. */
  async badgeCheck(code: string) {
    const c = (code ?? '').trim();
    if (!c || c.length > 64) return { isBadge: false };
    const u = await this.db.user.findUnique({ where: { badgeHash: this.hashCode(c) }, select: { fullName: true, active: true } });
    if (!u) return { isBadge: false };
    return { isBadge: true, name: u.fullName, active: u.active };
  }

  async badgeLogin(code: string, ip = 'local') {
    const f = this.cardFails.get(ip);
    if (f && f.until > Date.now()) fail('محاولات كتير غلط.', 'استنى دقيقة وجرّب تاني، أو ادخل باسم المستخدم وكلمة المرور.', 429);
    const c = String(code ?? '').trim();
    const codeKey = c ? this.hashCode(c) : '';
    if (codeKey && this.cardByCode.lockedFor(codeKey))
      fail('محاولات كتير على الكارت ده.', 'كلّم صاحب المحل، أو ادخل باسم المستخدم وكلمة المرور.', 429);
    let u = c ? await this.db.user.findUnique({ where: { badgeHash: this.hashCode(c) } }) : null;
    if (c && !u) { // a badge set in KAYAN also signs in here (only when Lite is connected to KAYAN)
      const company = (await this.db.setting.findUnique({ where: { key: 'kayanCompanyId' } }))?.value;
      if (company) u = await this.db.user.findFirst({ where: { kayanBadgeHash: kayanBadgeHash(company, c) } });
    }
    if (!u || !u.active || u.role !== 'CASHIER') {
      const prev = f && f.until <= Date.now() && f.until !== 0 ? 0 : (f?.n ?? 0);
      const n = prev + 1;
      this.cardFails.set(ip, n >= 5 ? { n: 0, until: Date.now() + 60_000 } : { n, until: 0 });
      if (codeKey) this.cardByCode.fail(codeKey);
      await audit(this.db, { action: 'login_fail', userName: u?.fullName ?? '—', detail: 'محاولة دخول بكارت غلط أو ملغي' });
      fail(u && !u.active ? 'الحساب موقوف.' : 'الكارت ده مش معروف أو اتلغى.', 'كلّم صاحب المحل علشان يصدر كارت جديد، أو ادخل باسم المستخدم وكلمة المرور.', 401);
    }
    this.cardFails.delete(ip);
    if (codeKey) this.cardByCode.clear(codeKey);
    return { token: await this.signIn(u), role: u.role, perms: permsOf(u), name: u.fullName, mustChangePassword: false };
  }

  /** Verifies an owner or manager login (used to approve a cashier's large return). */
  async verifyApprover(username: string, password: string) {
    const key = normalizeName(username);
    if (this.approverFails.lockedFor(key))
      fail('محاولات كتير غلط للموافقة.', 'استنى 5 دقايق وجرّب تاني، أو اطلب من صاحب المحل يوافق بنفسه.', 429);
    const u = await this.findByName(username);
    if (!u || !u.active || !permsOf(u).includes('return_unlimited') || !(await bcrypt.compare(password ?? '', u.passwordHash))) {
      this.approverFails.fail(key);
      fail('بيانات الموافقة غير صحيحة.', 'اطلب من المدير أو صاحب المحل يكتب اسمه وكلمة مروره.', 403);
    }
    this.approverFails.clear(key);
    return u!.id;
  }

  async changePassword(userId: number, oldPassword: string, newPassword: string, currentSession?: string) {
    const u = await this.db.user.findUnique({ where: { id: userId } });
    if (!u || !(await bcrypt.compare(oldPassword ?? '', u.passwordHash)))
      fail('كلمة المرور الحالية غير صحيحة.', 'اكتب كلمة المرور الحالية كما هي.');
    this.checkPassword(newPassword, 'كلمة المرور الجديدة', u.username);
    // the shipped default is known to anyone: it must never survive as the shop's own password
    if (newPassword === 'admin1234') fail('كلمة المرور دي هي الافتراضية اللي أي حد يعرفها.', 'اكتب كلمة مرور من عندك، مش admin1234.');
    if (newPassword === oldPassword) fail('كلمة المرور الجديدة نفس القديمة.', 'اختار كلمة مرور مختلفة.');
    await this.db.user.update({ where: { id: userId }, data: { passwordHash: await bcrypt.hash(newPassword, 10), mustChangePassword: false } });
    // every other session ends here; the one that chose the new password keeps going. A session from before this
    // build has no id of its own, so it gets a new token to continue with.
    const keep = currentSession ?? newSessionId();
    await endSessions(this.db, userId, keep);
    return currentSession ? { ok: true } : { ok: true, token: await this.jwt.signAsync({ sub: userId, role: u.role, jti: keep }) };
  }

  /** A token for this user, with its own id on the user's list of open sessions so it can be ended later. */
  private async signIn(u: { id: number; role: Role }, extra: Record<string, unknown> = {}) {
    const jti = newSessionId();
    await addSession(this.db, u.id, jti);
    return this.jwt.signAsync({ sub: u.id, role: u.role, jti, ...extra });
  }

  /** Signing out: the till forgets the token, and the server refuses it from now on. */
  async logout(userId: number) {
    await endSessions(this.db, userId, null);
    return { ok: true };
  }
}
