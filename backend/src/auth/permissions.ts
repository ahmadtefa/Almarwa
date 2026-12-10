export type Role = 'OWNER' | 'MANAGER' | 'CASHIER';
export type Perm =
  | 'sell' | 'return' | 'return_unlimited' | 'discount_unlimited' | 'price_edit' | 'credit_sale' | 'cost'
  | 'items_edit' | 'items_delete' | 'stock_manage' | 'stock_receive' | 'stock_count' | 'stock_writeoff' | 'purchase' | 'void_inv'
  | 'reports' | 'shifts_all' | 'company_stores' | 'users' | 'settings' | 'backup' | 'license' | 'owner';

/** Permissions the owner may tick per user. The rest (users, settings, backup, licence, deleting items) stay with the owner. */
export const TICKABLE: readonly Perm[] = ['sell', 'return', 'return_unlimited', 'discount_unlimited', 'price_edit', 'credit_sale', 'cost', 'items_edit', 'stock_manage', 'stock_receive', 'stock_count', 'stock_writeoff', 'purchase', 'void_inv', 'reports', 'shifts_all', 'company_stores'];

export const OWNER_ALL: readonly Perm[] = [...TICKABLE, 'items_delete', 'users', 'settings', 'backup', 'license', 'owner'];

/** Ready-made permissions per user type (owner: everything; manager: running the shop; cashier: selling). */
export const ROLE_PERMS: Record<Role, readonly Perm[]> = {
  OWNER: OWNER_ALL,
  MANAGER: ['sell', 'return', 'return_unlimited', 'discount_unlimited', 'price_edit', 'credit_sale', 'cost', 'items_edit', 'stock_manage', 'purchase', 'void_inv', 'reports', 'shifts_all'],
  CASHIER: ['sell', 'return'],
};

export type Job = 'CASHIER' | 'ACCOUNTANT' | 'MANAGER' | 'STOREKEEPER';
/** Ready-made set per job. The owner can tick or untick afterwards. */
export const JOB_PERMS: Record<Job, readonly Perm[]> = {
  CASHIER: ['sell', 'return'],
  ACCOUNTANT: ['reports', 'cost', 'shifts_all'],
  MANAGER: ROLE_PERMS.MANAGER,
  STOREKEEPER: ['items_edit', 'stock_manage', 'stock_receive', 'stock_count', 'stock_writeoff', 'purchase', 'cost'],
};
export const JOB_LABEL: Record<Job, string> = { CASHIER: 'كاشير', ACCOUNTANT: 'محاسب', MANAGER: 'مدير', STOREKEEPER: 'أمين مخزن' };
export const PERM_LABEL: Record<string, string> = {
  sell: 'البيع والتعليق', return: 'مرتجع في الحد المسموح', return_unlimited: 'مرتجع بلا حد', discount_unlimited: 'خصم بلا حد',
  price_edit: 'تغيير السعر أثناء البيع', credit_sale: 'بيع آجل لعميل', cost: 'يشوف التكلفة والربح', items_edit: 'الأصناف: إضافة وتعديل', stock_manage: 'المخزون: استلام وجرد وتسوية',
  stock_receive: 'استلام بدون فاتورة', stock_count: 'جرد المخزون', stock_writeoff: 'إعدام بدون فاتورة',
  purchase: 'فواتير الشراء والموردين', void_inv: 'إلغاء فاتورة',
  reports: 'التقارير والمصروفات والحسابات', shifts_all: 'قفل ورديات الكل',
  company_stores: 'يشوف مخازن المروه (عرض فقط)',
};

/** What a user may do: owner = everything; else the owner's ticks if saved; else the type's ready-made set. */
export function permsOf(u: { role: string; job?: string | null; perms?: string | null }): Perm[] {
  if (u.role === 'OWNER') return [...OWNER_ALL];
  if (u.perms !== null && u.perms !== undefined) return u.perms.split(',').filter(x => (TICKABLE as readonly string[]).includes(x)) as Perm[];
  if (u.job && JOB_PERMS[u.job as Job]) return [...JOB_PERMS[u.job as Job]];
  return [...(ROLE_PERMS[u.role as Role] ?? [])];
}
export const can = (u: { role: string; job?: string | null; perms?: string | null }, perm: Perm) => permsOf(u).includes(perm);

export const ROLE_LABEL: Record<Role, string> = { OWNER: 'مالك', MANAGER: 'مدير', CASHIER: 'كاشير' };
