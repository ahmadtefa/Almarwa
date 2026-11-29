export type Role = 'OWNER' | 'MANAGER' | 'CASHIER';
export type Perm =
  | 'sell' | 'return' | 'return_unlimited' | 'items_edit' | 'items_delete' | 'stock_manage'
  | 'reports' | 'shifts_all' | 'users' | 'settings' | 'backup' | 'license' | 'owner';

/** Ready-made permissions per user type (owner: everything; manager: running the shop; cashier: selling). */
export const ROLE_PERMS: Record<Role, readonly Perm[]> = {
  OWNER: ['sell', 'return', 'return_unlimited', 'items_edit', 'items_delete', 'stock_manage', 'reports', 'shifts_all', 'users', 'settings', 'backup', 'license', 'owner'],
  MANAGER: ['sell', 'return', 'return_unlimited', 'items_edit', 'stock_manage', 'reports', 'shifts_all'],
  CASHIER: ['sell', 'return'],
};

export const can = (role: string, perm: Perm) => (ROLE_PERMS[role as Role] ?? []).includes(perm);

export const ROLE_LABEL: Record<Role, string> = { OWNER: 'مالك', MANAGER: 'مدير', CASHIER: 'كاشير' };
