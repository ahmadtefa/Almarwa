import { Module } from '@nestjs/common';
import { APP_GUARD } from '@nestjs/core';
import { JwtModule } from '@nestjs/jwt';
import { PrismaService } from './prisma.service';
import { AuthController } from './auth/auth.controller';
import { AuthService } from './auth/auth.service';
import { AuthGuard } from './auth/guard';
import { ItemsController } from './items/items.controller';
import { StockController } from './stock/stock.controller';
import { StockService } from './stock/stock.service';
import { SalesController } from './sales/sales.controller';
import { SalesService } from './sales/sales.service';
import { ShiftsService } from './shifts/shifts.service';
import { ReportsController } from './reports/reports.controller';

@Module({
  imports: [JwtModule.register({ global: true, secret: process.env.JWT_SECRET ?? 'dev-only-change-me', signOptions: { expiresIn: '12h' } })],
  controllers: [AuthController, ItemsController, StockController, SalesController, ReportsController],
  providers: [PrismaService, AuthService, StockService, SalesService, ShiftsService, { provide: APP_GUARD, useClass: AuthGuard }],
})
export class AppModule {}
