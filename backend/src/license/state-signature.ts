import { createHmac, timingSafeEqual } from 'node:crypto';
import { jwtSecret } from '../common/install-secret';

/**
 * The licence state is one row in the settings table. Signing it with the install's own secret means a shop that
 * edits that row by hand does not activate the program: the row only counts while the signature matches. The
 * secret is the same per-install one the sessions are signed with, written by the installer into the data folder.
 */
// Not a secret: a fixed suffix that keeps this signature from ever matching another
// HMAC made with the same install secret. The secret itself is jwtSecret(), which the
// installer writes into the data folder and which never appears in the code.
const STATE_DOMAIN = '|almarwa-license-state';

export function signLicenseState(state: unknown): string {
  return createHmac('sha256', `${jwtSecret()}${STATE_DOMAIN}`).update(JSON.stringify(state)).digest('hex');
}

export function licenseStateSignatureOk(state: unknown, sig: unknown): boolean {
  const given = Buffer.from(String(sig ?? ''), 'hex');
  const want = Buffer.from(signLicenseState(state), 'hex');
  return given.length === want.length && given.length > 0 && timingSafeEqual(given, want);
}
