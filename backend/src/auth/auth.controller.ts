import { Body, Controller, Delete, Get, Param, ParseIntPipe, Post, Put, Query, Req } from '@nestjs/common';
import { AuthService } from './auth.service';
import { AllowMustChange, Need, NeedAny, Public } from './guard';
import { clientAddress } from '../common/net';

@Controller('auth')
export class AuthController {
  constructor(private s: AuthService) {}
  @Public() @Post('login') login(@Body() b: { username: string; password: string }, @Req() r: any) { return this.s.login(b.username, b.password, clientAddress(r)); }
  @Public() @Post('badge-login') badge(@Body() b: { code: string }, @Req() r: any) { return this.s.badgeLogin(b.code, clientAddress(r)); }
  @Public() @Get('switch-users') switchUsers() { return this.s.switchUsers(); }
  /** الكود اللي اتقرأ على القارئ كارت دخول كاشير ولا باركود صنف؟ من غير ما يسجّل دخول أو يغيّر حد. */
  @NeedAny('sell', 'users') @Get('badge-check') badgeCheck(@Query('code') code: string) { return this.s.badgeCheck(code); }
  @Public() @Post('switch') switchLogin(@Body() b: { userId: number; pin: string }, @Req() r: any) { return this.s.switchLogin(Number(b?.userId), b?.pin, clientAddress(r)); }
  @AllowMustChange() @Post('change-password') change(@Body() b: any, @Req() r: any) { return this.s.changePassword(r.user.sub, b.oldPassword, b.newPassword, r.user.jti); }
  /** الخروج: الجلسة بتتقفل على السيرفر كمان، مش في التطبيق بس. */
  @Post('logout') logout(@Req() r: any) { return this.s.logout(r.user.sub); }
  @Need('users') @Post('users') create(@Body() b: any) { return this.s.createUser(b.username, b.password, b.fullName, b.role ?? 'CASHIER', b.job, b.perms, b.pin); }
}

@Controller('users')
export class UsersController {
  constructor(private s: AuthService) {}
  @Need('users') @Get() list() { return this.s.listUsers(); }
  @Need('users') @Post() create(@Body() b: any) { return this.s.createUser(b.username, b.password, b.fullName, b.role ?? 'CASHIER', b.job, b.perms, b.pin); }
  @Need('users') @Put(':id') update(@Param('id', ParseIntPipe) id: number, @Body() b: any, @Req() r: any) { return this.s.updateUser(r.user.sub, id, b); }
  @Need('users') @Put(':id/badge') setBadge(@Param('id', ParseIntPipe) id: number, @Body() b: { code?: string }) { return this.s.setBadge(id, b?.code); }
  @Need('users') @Delete(':id/badge') clearBadge(@Param('id', ParseIntPipe) id: number) { return this.s.clearBadge(id); }
}
