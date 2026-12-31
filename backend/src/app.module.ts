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
import { StocktakesController } from './stock/stocktakes.controller';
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
import { PartyBalanceService } from './parties/party-balance.service';
import { InstallmentsController } from './installments/installments.controller';
import { NetworkController } from './network/network.controller';
import { CertificateController } from './network/cert.controller';
import { PingController } from './common/ping.controller';
import { ReportsController } from './reports/reports.controller';
import { PurchasesController } from './purchases/purchases.controller';
import { AlertsController } from './alerts/alerts.controller';
import { PurchasesService } from './purchases/purchases.service';
import { SetupController } from './setup/setup.controller';
import { LoyaltyController } from './loyalty/loyalty.controller';
import { LoyaltyService } from './loyalty/loyalty.service';
import { DisplayController, TvController } from './display/display.controller';
import { KayanController } from './kayan/kayan.controller';
import { KayanService } from './kayan/kayan.service';
import { DataVersionController } from './common/data-version.controller';
import { AuditLockService } from './common/audit-lock';
import { AccountsController } from './accounts/accounts.controller';
import { AccountsService } from './accounts/accounts.service';

// The install's own secret (sessions and the licence row are signed with it). Kept in its own module so the
// licence can sign with it without importing this one.
import { jwtSecret } from './common/install-secret';
export { jwtSecret };

@Module({
  imports: [JwtModule.registerAsync({ global: true, useFactory: () => ({ secret: jwtSecret(), signOptions: { expiresIn: '12h' } }) })],
  controllers: [AccountsController, StocktakesController, PingController, AuthController, UsersController, ProfileController, ItemsController, CategoriesController, StockController, SalesController, ReportsController, ExpensesController, PartiesController, InstallmentsController, NetworkController, CertificateController, SettingsController, LicenseController, BackupController, PurchasesController, AlertsController, SetupController, LoyaltyController, ActivitiesController, AuditController, KayanController, DisplayController, TvController, DataVersionController],
  providers: [PartyBalanceService, AuditLockService, AccountsService, KayanService, LoyaltyService, PrismaService, LicenseService, BackupService, AuthService, StockService, SalesService, PurchasesService, ShiftsService, DrawerService, { provide: APP_FILTER, useClass: DbErrorsFilter }, { provide: APP_GUARD, useClass: AuthGuard }, { provide: APP_INTERCEPTOR, useClass: ActivityInterceptor }, { provide: APP_INTERCEPTOR, useClass: HideCostInterceptor }],
})
export class AppModule {}
