import { JOB_PERMS, OWNER_ALL, PERM_LABEL, Perm, ROLE_PERMS, TICKABLE, can, permsOf } from '../src/auth/permissions';

/** The fresh-install Admin is the owner: he must hold every permission the build ships, now and after any future addition. */
describe('permissions: the owner holds everything, and every permission has a name and a screen rule', () => {
  const ALL: Perm[] = ['sell', 'return', 'return_unlimited', 'discount_unlimited', 'price_edit', 'credit_sale', 'cost',
    'items_edit', 'items_delete', 'stock_manage', 'stock_receive', 'stock_count', 'stock_writeoff', 'purchase', 'void_inv',
    'reports', 'shifts_all', 'company_stores', 'users', 'settings', 'backup', 'license', 'owner'];

  it('the owner is granted every permission the build ships', () => {
    const owner = { role: 'OWNER' as const };
    for (const p of ALL) expect(can(owner, p)).toBe(true);
    expect([...OWNER_ALL].sort()).toEqual([...ALL].sort());
    expect(permsOf(owner).sort()).toEqual([...ALL].sort());
  });

  it('price_edit and items_edit are both in the owner set, and price_edit is tickable for staff', () => {
    expect(OWNER_ALL).toContain('price_edit');
    expect(OWNER_ALL).toContain('items_edit');
    expect(TICKABLE).toContain('price_edit');
    expect(TICKABLE).toContain('items_edit');
  });

  // «يشوف مخازن المروه» is deliberately in no ready-made set: the owner ticks it, person by person.
  const TICKED_ONLY: Perm[] = ['company_stores'];

  it('seeing the company\'s other stores is never part of a ready-made set, a manager does not get it by being a manager', () => {
    for (const set of [ROLE_PERMS.MANAGER, ROLE_PERMS.CASHIER, ...Object.values(JOB_PERMS)]) expect(set).not.toContain('company_stores');
    expect(TICKABLE).toContain('company_stores');
    expect(can({ role: 'MANAGER' }, 'company_stores')).toBe(false);
    expect(can({ role: 'MANAGER', perms: 'sell,company_stores' }, 'company_stores')).toBe(true);
  });

  it('every tickable permission carries an Arabic label and is granted by at least one ready-made set', () => {
    for (const p of TICKABLE.filter((x) => !TICKED_ONLY.includes(x))) {
      expect({ p, label: PERM_LABEL[p] }.label).toBeTruthy();
      const granted = [ROLE_PERMS.MANAGER, ...Object.values(JOB_PERMS)].some(set => (set as readonly string[]).includes(p));
      expect({ p, granted }).toEqual({ p, granted: true });
    }
  });

  it('a manager keeps the till and the shop: price edit, items, stock, purchase, void, reports', () => {
    const m = { role: 'MANAGER' as const };
    for (const p of ['sell', 'return', 'price_edit', 'items_edit', 'stock_manage', 'purchase', 'void_inv', 'reports', 'cost', 'discount_unlimited'] as Perm[]) {
      expect({ p, ok: can(m, p) }).toEqual({ p, ok: true });
    }
    expect(can(m, 'users')).toBe(false);
    expect(can(m, 'settings')).toBe(false);
    expect(can(m, 'backup')).toBe(false);
  });
});
