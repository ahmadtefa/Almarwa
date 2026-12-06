import { Body, Controller, Delete, Get, Param, Post, Query } from '@nestjs/common';
import { Need } from '../auth/guard';
import { KayanService } from './kayan.service';

/**
 * The optional KAYAN connection. Pairing, unlinking and the full status are for the manager only (the «settings»
 * permission); any signed-in user may read the short state (connected, how many sales wait).
 */
@Controller('kayan')
export class KayanController {
  constructor(private s: KayanService) {}
  @Get('state') state() { return this.s.state(); }
  @Need('settings') @Get('status') status() { return this.s.status(); }
  @Need('settings') @Post('pair') pair(@Body() b: { server?: string; deviceCode?: string; pairingCode?: string }) { return this.s.pair(b?.server ?? '', b?.deviceCode ?? '', b?.pairingCode ?? ''); }
  @Need('settings') @Post('sync') sync() { void this.s.sync(); return this.s.state(); }
  /// The office's catalogue and customers as they stood at the last sync: read
  /// only, for the cashier who needs to look, never to change.
  @Need('sell') @Get('items') items(@Query('q') q?: string) { return this.s.mirrorItems(q ?? ''); }
  @Need('sell') @Get('customers') customers(@Query('q') q?: string) { return this.s.mirrorCustomers(q ?? ''); }
  @Need('settings') @Delete('pair') unpair() { return this.s.unpair(); }
  /// One held sale, sent again on its own, by the manager.
  @Need('settings') @Post('retry/:saleId') retry(@Param('saleId') saleId: string) { return this.s.retrySale(Number(saleId)); }
  /// One held return, sent again on its own, by the manager.
  @Need('settings') @Post('retry-return/:returnId') retryReturn(@Param('returnId') returnId: string) { return this.s.retryReturn(Number(returnId)); }
  @Need('settings') @Get('resend/preview') preview(@Query('days') days?: string) { return this.s.resendPreview(Number(days ?? 30)); }
  @Need('settings') @Post('resend') resend(@Body() b: { days?: number }) { return this.s.resend(Number(b?.days ?? 30)); }
}
