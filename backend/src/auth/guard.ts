import { CanActivate, ExecutionContext, Injectable, SetMetadata } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { JwtService } from '@nestjs/jwt';
import { PrismaService } from '../prisma.service';
import { LicenseService } from '../license/license.service';
import { fail } from '../common/errors';
import { isLocalRequest } from '../common/net';
import { sessionState } from './sessions';
import { Perm, PERM_LABEL, can, permsOf } from './permissions';
import { audit } from '../common/audit';

export const OwnerOnly = () => SetMetadata('need', 'owner');
/** Requires a permission from the role's ready-made set (see permissions.ts). */
export const Need = (p: Perm) => SetMetadata('need', p);
/**
 * Accepts any ONE of these permissions. Used where a screen is reachable from
 * more than one kind of user: the parties list is opened from the invoices
 * screen (reports) and from the till (sell), and a user who can see the door
 * must not be refused when he walks through it.
 */
export const NeedAny = (...perms: Perm[]) => SetMetadata('needAny', perms);
export const AllowMustChange = () => SetMetadata('allowMustChange', true);
export const Public = () => SetMetadata('public', true);

@Injectable()
export class AuthGuard implements CanActivate {
  constructor(private jwt: JwtService, private ref: Reflector, private db: PrismaService, private lic: LicenseService) {}
  /**
   * True while an owner still signs in with the password the Setup shipped: the till's first hour, before anyone
   * has chosen a real password. Nothing off this PC is answered until then, so a shop that leaves the program on
   * the default password cannot be reached from the network. One indexed count, and it is false for every shop
   * that has set its password. A stopped account cannot hold the network shut: it is counted only while it is active.
   */
  private async shippedPasswordOpen(): Promise<boolean> {
    return (await this.db.user.count({ where: { role: 'OWNER', mustChangePassword: true, active: true } })) > 0;
  }


  /**
   * A refused action leaves a line in «سجل العمليات» before the refusal goes back: who tried, from which screen
   * (the request path), and what was needed. The log never blocks the answer — if writing it fails, the refusal
   * still goes out and the failure shows up on the log screen instead.
   */
  private async denied(req: any, u: { id: number; fullName?: string }, what: string, need: string) {
    await audit(this.db, {
      action: 'perm_denied',
      userId: u.id,
      userName: u.fullName,
      ref: `${req.method ?? ''} ${String(req.path ?? req.url ?? '')}`.slice(0, 120),
      detail: `محتاج ${what}`.slice(0, 200),
    });
  }

  async canActivate(ctx: ExecutionContext) {
    const h = [ctx.getHandler(), ctx.getClass()];
    const req = ctx.switchToHttp().getRequest();
    if (!isLocalRequest(req) && (await this.shippedPasswordOpen()))
      fail('المروه لسه بكلمة سر المالك الافتراضية، فمش بيرد على أي جهاز تاني على الشبكة.',
        'غيّر كلمة سر المالك من شاشة الدخول: اقفل المروه وافتحه على جهاز المحل، وادخل بحساب صاحب المحل، ولما البرنامج يطلب كلمة مرور جديدة اكتبها هناك. التغيير من شاشة المستخدمين لوحده مش بيفتح الشبكة.', 403);
    if (this.ref.getAllAndOverride('public', h)) return true;
    const t = (req.headers.authorization ?? '').replace(/^Bearer /, '');
    try { req.user = await this.jwt.verifyAsync(t); }
    catch { fail('انتهت الجلسة أو لم تسجل الدخول.', 'سجّل الدخول من جديد.', 401); }
    const u = await this.db.user.findUnique({ where: { id: req.user.sub } });
    if (!u || !u.active) fail('الحساب موقوف.', 'اطلب من صاحب المحل يفعّله.', 401);
    req.user.role = u.role;
    req.user.perms = permsOf(u);
    // A password change, a reset or a sign-out ends the sessions that came before it, so a token copied off the
    // machine stops working instead of staying good for its twelve hours.
    const state = await sessionState(this.db, u.id, req.user.jti);
    if (state === 'gone') fail('الجلسة دي انتهت.', 'سجّل الدخول من جديد.', 401);
    // خمول: الشاشة بتتقفل لوحدها عشان تابلت الكاشير اللي اتساب مفتوح ما يبيعش باسم حد تاني
    if (state === 'idle')
      fail('الجلسة اتقفلت لأن مفيش حركة من فترة.', 'اكتب كلمة السر تاني عشان تكمّل من نفس المكان.', 401);
    if (u.mustChangePassword && req.user.pin !== true && !this.ref.getAllAndOverride('allowMustChange', h)) // a PIN session: the PIN itself is the owner's credential
      fail('لازم تغيّر كلمة المرور قبل ما تكمل.', 'افتح «تغيير كلمة المرور» واكتب كلمة جديدة.', 403);
    // expired licence: read-only (viewing, reports, backup, activation still work)
    const path: string = req.path ?? '';
    if (req.method !== 'GET' && !path.startsWith('/license') && !path.startsWith('/backup') && !path.startsWith('/auth/change-password')
        && (await this.lic.status()).mode === 'expired')
      fail('انتهت فترة التجربة أو الترخيص.', 'افتح شاشة التفعيل (زر «تفعيل» أعلى الشاشة أو من الإعدادات) واكتب كود التفعيل من المورّد. بياناتك محفوظة وتقدر تشوفها.', 402);
    const need = this.ref.getAllAndOverride<Perm | undefined>('need', h);
    if (need && !can(u, need)) {
      await this.denied(req, u, `صلاحية «${PERM_LABEL[need] ?? need}»`, need);
      const ownerOnly = need === 'owner' || need === 'users' || need === 'settings' || need === 'backup' || need === 'license';
      fail(ownerOnly ? 'الإجراء ده لصاحب المحل فقط.' : `مالكش صلاحية «${PERM_LABEL[need] ?? need}».`,
        ownerOnly ? 'ادخل بحساب صاحب المحل.' : 'اطلب من صاحب المحل يفعّل لك الصلاحية من شاشة المستخدمين، أو ادخل بحساب عنده الصلاحية دي.', 403);
    }
    const needAny = this.ref.getAllAndOverride<Perm[] | undefined>('needAny', h);
    if (needAny && needAny.length > 0 && !needAny.some((p) => can(u, p))) {
      const labels = needAny.map((p) => `«${PERM_LABEL[p] ?? p}»`).join(' أو ');
      await this.denied(req, u, `واحدة من ${labels}`, needAny.join('|'));
      fail(`مالكش صلاحية ${labels}.`, 'اطلب من صاحب المحل يفعّل لك واحدة من الصلاحيات دي من شاشة المستخدمين.', 403);
    }
    return true;
  }
}
