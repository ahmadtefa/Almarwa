import { Body, Controller, Post, Req } from '@nestjs/common';
import { AuthService } from './auth.service';
import { AllowMustChange, OwnerOnly, Public } from './guard';

@Controller('auth')
export class AuthController {
  constructor(private s: AuthService) {}
  @Public() @Post('login') login(@Body() b: { username: string; password: string }) { return this.s.login(b.username, b.password); }
  @AllowMustChange() @Post('change-password') change(@Body() b: any, @Req() r: any) { return this.s.changePassword(r.user.sub, b.oldPassword, b.newPassword); }
  @OwnerOnly() @Post('users') create(@Body() b: any) { return this.s.createUser(b.username, b.password, b.fullName, b.role ?? 'CASHIER'); }
}
