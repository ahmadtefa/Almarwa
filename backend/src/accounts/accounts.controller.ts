import { Body, Controller, Delete, Get, Param, ParseIntPipe, Post, Put, Query, Req } from '@nestjs/common';
import { Need } from '../auth/guard';
import { AccountsService } from './accounts.service';

/**
 * الخزنة والبنك: قايمة حسابات، لكل واحد رصيده وكشفه، وحركة بإيد بسبب مكتوب.
 * الشوف والحركة لصاحب المحل والمدير (صلاحية التقارير) — الكاشير مابيشوفش الخزنة ولا البنك.
 */
@Need('reports')
@Controller('accounts')
export class AccountsController {
  constructor(private accounts: AccountsService) {}

  @Get() async list() { return { accounts: await this.accounts.list() }; }

  @Post() async create(@Body() b: { type?: string; name?: string }) { return this.accounts.create(b?.type, b?.name); }

  @Put(':id') async rename(@Param('id', ParseIntPipe) id: number, @Body() b: { name?: string }) { return this.accounts.rename(id, b?.name); }

  @Delete(':id') async remove(@Param('id', ParseIntPipe) id: number) { return this.accounts.remove(id); }

  @Get('transfers') async transfers(@Query('from') from?: string, @Query('to') to?: string) {
    const where: any = {};
    const f = from ? new Date(from) : null, t = to ? new Date(to) : null;
    if (f && !isNaN(f.getTime())) where.at = { ...(where.at ?? {}), gte: f };
    if (t && !isNaN(t.getTime())) where.at = { ...(where.at ?? {}), lte: t };
    return { transfers: await this.accounts.transfers(where) };
  }

  @Post('transfer') async transfer(@Body() b: { fromAccountId?: number; toAccountId?: number; amountPiasters?: number; reason?: string; date?: string }, @Req() r: any) {
    return this.accounts.transfer(r.user.sub, b?.fromAccountId, b?.toAccountId, b?.amountPiasters, b?.reason, b?.date);
  }

  @Get(':id/moves') async moves(@Param('id', ParseIntPipe) id: number, @Query('from') from?: string, @Query('to') to?: string) {
    return this.accounts.statement(id, from, to);
  }

  @Post(':id/move') async move(@Param('id', ParseIntPipe) id: number,
    @Body() b: { direction?: string; amountPiasters?: number; reason?: string }, @Req() r: any) {
    return this.accounts.manual(r.user.sub, id, b?.direction, b?.amountPiasters, b?.reason);
  }
}
