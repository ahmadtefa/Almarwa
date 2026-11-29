import { createHash, createPublicKey } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

/** The Setup embeds distribution/public-key.pem: it must be the vendor's PUBLIC Ed25519 key, never a private key, and the expected one. */
describe('vendor public key in the repo', () => {
  const pem = readFileSync(join(__dirname, '../../distribution/public-key.pem'), 'utf8');
  it('is a public Ed25519 key', () => {
    expect(pem).not.toMatch(/PRIVATE KEY/);
    const k = createPublicKey(pem);
    expect([k.type, k.asymmetricKeyType]).toEqual(['public', 'ed25519']);
  });
  it('has the fingerprint the key generator shows', () => {
    const fp = createHash('sha256').update(createPublicKey(pem).export({ format: 'der', type: 'spki' })).digest('hex').toUpperCase().slice(0, 32).replace(/(.{4})(?=.)/g, '$1-');
    expect(fp).toBe('F932-38B0-CDC0-A81D-345F-160C-F8DC-DBB7');
  });
});
