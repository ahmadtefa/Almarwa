import { Body, Controller, Get, Post } from '@nestjs/common';
import { LicenseService } from './license.service';
import { OwnerOnly } from '../auth/guard';

@Controller('license')
export class LicenseController {
  constructor(private s: LicenseService) {}
  @Get() async status() { return { ...(await this.s.status(true)), keyId: this.s.keyFingerprint() }; }
  @OwnerOnly() @Get('request') request() { return this.s.requestCode(); }
  @OwnerOnly() @Post('activate') activate(@Body() b: { code: string }) { return this.s.activate(b.code); }
}
