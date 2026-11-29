import { CanActivate, ExecutionContext, Injectable, SetMetadata } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { JwtService } from '@nestjs/jwt';
import { PrismaService } from '../prisma.service';
import { fail } from '../common/errors';

export const OwnerOnly = () => SetMetadata('ownerOnly', true);
export const AllowMustChange = () => SetMetadata('allowMustChange', true);
export const Public = () => SetMetadata('public', true);

@Injectable()
export class AuthGuard implements CanActivate {
  constructor(private jwt: JwtService, private ref: Reflector, private db: PrismaService) {}
  async canActivate(ctx: ExecutionContext) {
    const h = [ctx.getHandler(), ctx.getClass()];
    if (this.ref.getAllAndOverride('public', h)) return true;
    const req = ctx.switchToHttp().getRequest();
    const t = (req.headers.authorization ?? '').replace(/^Bearer /, '');
    try { req.user = await this.jwt.verifyAsync(t); }
    catch { fail('انتهت الجلسة أو لم تسجل الدخول.', 'سجّل الدخول من جديد.', 401); }
    const u = await this.db.user.findUnique({ where: { id: req.user.sub } });
    if (!u || !u.active) fail('الحساب موقوف.', 'اطلب من صاحب المحل يفعّله.', 401);
    req.user.role = u.role;
    if (u.mustChangePassword && !this.ref.getAllAndOverride('allowMustChange', h))
      fail('لازم تغيّر كلمة المرور قبل ما تكمل.', 'افتح «تغيير كلمة المرور» واكتب كلمة جديدة.', 403);
    if (this.ref.getAllAndOverride('ownerOnly', h) && req.user.role !== 'OWNER')
      fail('الإجراء ده لصاحب المحل فقط.', 'ادخل بحساب صاحب المحل.', 403);
    return true;
  }
}
