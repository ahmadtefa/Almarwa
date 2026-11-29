import { CanActivate, ExecutionContext, Injectable, SetMetadata } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { JwtService } from '@nestjs/jwt';
import { fail } from '../common/errors';

export const OwnerOnly = () => SetMetadata('ownerOnly', true);
export const Public = () => SetMetadata('public', true);

@Injectable()
export class AuthGuard implements CanActivate {
  constructor(private jwt: JwtService, private ref: Reflector) {}
  async canActivate(ctx: ExecutionContext) {
    const h = [ctx.getHandler(), ctx.getClass()];
    if (this.ref.getAllAndOverride('public', h)) return true;
    const req = ctx.switchToHttp().getRequest();
    const t = (req.headers.authorization ?? '').replace(/^Bearer /, '');
    try { req.user = await this.jwt.verifyAsync(t); }
    catch { fail('انتهت الجلسة أو لم تسجل الدخول.', 'سجّل الدخول من جديد.', 401); }
    if (this.ref.getAllAndOverride('ownerOnly', h) && req.user.role !== 'OWNER')
      fail('الإجراء ده لصاحب المحل فقط.', 'ادخل بحساب صاحب المحل.', 403);
    return true;
  }
}
