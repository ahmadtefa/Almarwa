import { DbErrorsFilter } from './common/db-errors.filter';
import { Module } from '@nestjs/common';
import { APP_FILTER, APP_GUARD, APP_INTERCEPTOR } from '@nestjs/core';
import { HideCostInterceptor } from './auth/hide-cost.interceptor';
import { ActivityInterceptor } from './common/activity.interceptor';
import { ActivitiesController } from './activities/activities.controller';
import { AuditController } from './audit/audit.controller';
import { JwtModule } from '@nestjs/jwt';
import { PrismaService } from './prisma.service';
import { AuthController, UsersController } from './auth/auth.controller';
import { AuthService } from './auth/auth.service';
import { AuthGuard } from './auth/guard';
import { ItemsController } from './items/items.controller';
import { StockController } from './stock/stock.controller';
import { StockService } from './stock/stock.service';
import { SalesController } from './sales/sales.controller';
import { SalesService } from './sales/sales.service';
import { ShiftsService } from './shifts/shifts.service';
import { DrawerService } from './shifts/drawer.service';
import { ProfileController } from './auth/profile.controller';
import { SettingsController } from './settings/settings.controller';
import { LicenseController } from './license/license.controller';
import { LicenseService } from './license/license.service';
import { BackupController } from './backup/backup.controller';
import { BackupService } from './backup/backup.service';
import { CategoriesController } from './items/categories.controller';
import { ExpensesController } from './expenses/expenses.controller';
import { PartiesController } from './parties/parties.controller';
import { PingController } from './common/ping.controller';
import { ReportsController } from './reports/reports.controller';
import { PurchasesController } from './purchases/purchases.controller';
import { AlertsController } from './alerts/alerts.controller';
import { PurchasesService } from './purchases/purchases.service';
import { SetupController } from './setup/setup.controller';
import { LoyaltyController } from './loyalty/loyalty.controller';
import { LoyaltyService } from './loyalty/loyalty.service';
import { DisplayController } from './display/display.controller';
import { KayanController } from './kayan/kayan.controller';
import { KayanService } from './kayan/kayan.service';
import { DataVersionController } from './common/data-version.controller';

/** Read when the module starts, not when this file loads: the installer writes the per-install secret before the server starts, after the imports ran. Outside dev and test a missing secret stops the server instead of signing with a known one. */
export function jwtSecret(env: NodeJS.ProcessEnv = process.env): string {
  if (env.JWT_SECRET) return env.JWT_SECRET;
  if (env.NODE_ENV === 'development' || env.NODE_ENV === 'test') return 'dev-only-change-me';
  throw new Error('JWT_SECRET غير موجود: لا يمكن تشغيل السيرفر بمفتاح توقيع افتراضي. (JWT_SECRET is not set; refusing to sign sessions with a default key.)');
}

@Module({
  imports: [JwtModule.registerAsync({ global: true, useFactory: () => ({ secret: jwtSecret(), signOptions: { expiresIn: '12h' } }) })],
  controllers: [PingController, AuthController, UsersController, ProfileController, ItemsController, CategoriesController, StockController, SalesController, ReportsController, ExpensesController, PartiesController, SettingsController, LicenseController, BackupController, PurchasesController, AlertsController, SetupController, LoyaltyController, ActivitiesController, AuditController, KayanController, DisplayController, DataVersionController],
  providers: [KayanService, LoyaltyService, PrismaService, LicenseService, BackupService, AuthService, StockService, SalesService, PurchasesService, ShiftsService, DrawerService, { provide: APP_FILTER, useClass: DbErrorsFilter }, { provide: APP_GUARD, useClass: AuthGuard }, { provide: APP_INTERCEPTOR, useClass: ActivityInterceptor }, { provide: APP_INTERCEPTOR, useClass: HideCostInterceptor }],
})
export class AppModule {}
