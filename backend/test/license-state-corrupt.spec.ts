import { LicenseService } from '../src/license/license.service';
import { signLicenseState } from '../src/license/state-signature';

/**
 * A licence row that cannot be read must not throw: the program treats it as no
 * licence, says so in the log, and the shop can write the licence again.
 */
function serviceWith(value: string | null) {
  const rows = new Map<string, string>();
  if (value !== null) rows.set('licenseState', value);
  const db = {
    setting: {
      findUnique: async ({ where }: { where: { key: string } }) =>
        rows.has(where.key) ? { key: where.key, value: rows.get(where.key)! } : null,
      upsert: async ({ where, create }: { where: { key: string }; create: { key: string; value: string } }) => {
        if (!rows.has(where.key)) rows.set(create.key, create.value);
        return { key: where.key, value: rows.get(where.key)! };
      },
    },
  };
  return new LicenseService(db as never);
}

describe('the saved licence state', () => {
  it('reads a corrupt row as no licence instead of throwing', async () => {
    const service = serviceWith('{ this is not json');
    const status = await service.status(true);
    expect(status.mode).toBe('trial');
    expect(status.licenseId).toBeNull();
  });

  it('still reads a correctly signed row as licensed', async () => {
    const machineId = await serviceWith(null).machineId();
    const state = { machineId, licenseId: 'lic-1', seatLimit: 2, expiresAt: null, usedKeyIds: [] };
    const row = JSON.stringify({ v: 2, state, sig: signLicenseState(state) });
    const status = await serviceWith(row).status(true);
    expect(status.mode).toBe('licensed');
    expect(status.licenseId).toBe('lic-1');
  });
});
