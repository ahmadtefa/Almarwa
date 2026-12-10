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
  @Need('settings') @Post('pair') pair(@Body() b: { server?: string; deviceCode?: string; pairingCode?: string; companyCode?: string }) { return this.s.pair(b?.server ?? '', b?.deviceCode ?? '', b?.pairingCode ?? '', b?.companyCode ?? ''); }
  @Need('settings') @Post('company-code') companyCode(@Body() b: { code?: string }) { return this.s.setCompanyCode(b?.code ?? ''); }
  @Need('settings') @Post('sync') sync() { void this.s.sync(); return this.s.state(); }
  /// A complete reconcile, for the manager: read the whole office again, then send everything that can still go.
  @Need('settings') @Post('full-sync') fullSync() { return this.s.fullSync(); }
  /// The office's catalogue and customers as they stood at the last sync: read
  /// only, for the cashier who needs to look, never to change.
  @Need('sell') @Get('items') items(@Query('q') q?: string) { return this.s.mirrorItems(q ?? ''); }
  @Need('sell') @Get('customers') customers(@Query('q') q?: string) { return this.s.mirrorCustomers(q ?? ''); }
  /// The transfers waiting for this till's warehouse, read only: the approval
  /// is the office's, made by a manager account (owner decision, 1068 v5 3.2).
  @Need('sell') @Get('notices') notices() { return this.s.notices(); }
  /// The office's warehouses, for the list and the transfer form.
  @Need('sell') @Get('warehouses') warehouses() { return this.s.warehouses(); }
  /// This till's own store: the one it sells from. Every cashier may see it.
  @Need('sell') @Get('own-store') ownStore() { return this.s.ownStore(); }
  /// The company's other stores with their balances. Read only, and only for a user who has the separate
  /// «رؤية مخزن المروه» permission; the office must also have allowed it (`can`), or the list is empty.
  @Need('company_stores') @Get('company-stores') companyStores() { return this.s.companyStores(); }
  /// A transfer the shop asks the office to make, between any two warehouses.
  @Need('stock_manage') @Post('transfers') transfer(@Body() b: any) { return this.s.transfer(b ?? {}); }
  @Need('settings') @Delete('pair') unpair() { return this.s.unpair(); }
  /// One held sale, sent again on its own, by the manager.
  @Need('settings') @Post('retry/:saleId') retry(@Param('saleId') saleId: string) { return this.s.retrySale(Number(saleId)); }
  /// One held return, sent again on its own, by the manager.
  @Need('settings') @Post('retry-return/:returnId') retryReturn(@Param('returnId') returnId: string) { return this.s.retryReturn(Number(returnId)); }
  @Need('settings') @Get('resend/preview') preview(@Query('days') days?: string) { return this.s.resendPreview(Number(days ?? 30)); }
  @Need('settings') @Post('resend') resend(@Body() b: { days?: number }) { return this.s.resend(Number(b?.days ?? 30)); }
}
