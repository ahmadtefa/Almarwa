import { Body, Controller, Post } from '@nestjs/common';
import { AuthService } from './auth.service';
import { OwnerOnly, Public } from './guard';

@Controller('auth')
export class AuthController {
  constructor(private s: AuthService) {}
  @Public() @Post('login') login(@Body() b: { username: string; password: string }) { return this.s.login(b.username, b.password); }
  @OwnerOnly() @Post('users') create(@Body() b: any) { return this.s.createUser(b.username, b.password, b.fullName, b.role ?? 'CASHIER'); }
}
