import { Body, Controller, Get, Post } from '@nestjs/common';
import { LicenseService } from './license.service';
import { OwnerOnly } from '../auth/guard';

@Controller('license')
export class LicenseController {
  constructor(private s: LicenseService) {}
  @Get() status() { return this.s.status(true); }
  @OwnerOnly() @Get('request') request() { return this.s.requestCode(); }
  @OwnerOnly() @Post('activate') activate(@Body() b: { code: string }) { return this.s.activate(b.code); }
}
