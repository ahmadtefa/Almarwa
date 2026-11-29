import { tmpdir } from 'node:os';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { loadPublicKey, verifyKey } from '../src/license/key';

// The vendor tool in tools/license-generator must make keys the product accepts (own keypair per run, never a real key).
const tool = join(__dirname, '..', '..', 'tools', 'license-generator', 'kayan-license.mjs');
const home = mkdtempSync(join(tmpdir(), 'almarwa-gen-'));
const run = (...a: string[]) => execFileSync('node', [tool, '--home', home, ...a], { env: { ...process.env, KAYAN_KEY_PREFIX: 'ALM1', KAYAN_REQUEST_PREFIX: 'ALMREQ1' }, encoding: 'utf8' });

describe('vendor key tool', () => {
  it('issues ALM1 keys that the product verifies with the tool public key', () => {
    run('init');
    const pub = loadPublicKey(readFileSync(join(home, 'public-key.pem'), 'utf8'));
    const lic = run('licence', 'create', '--ref', 'shop-test', '--seats', '3', '--term', '1y');
    const id = /lic_[A-Za-z0-9._:-]+/.exec(lic)![0];
    const out = run('issue', 'activation', '--licence', id, '--machine', 'KM-AAAA-BBBB-CCCC-DDDD', '--term', '1y', '--seats', '3');
    const key = /ALM1\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/.exec(out)![0];
    const p = verifyKey(key, pub);
    expect(p.type).toBe('ACTIVATION');
    expect(p.machineId).toBe('KM-AAAA-BBBB-CCCC-DDDD');
    expect(p.seats).toEqual({ mode: 'CAP', value: 3 });
    // a key from another keypair is refused
    const otherHome = mkdtempSync(join(tmpdir(), 'almarwa-gen2-'));
    execFileSync('node', [tool, '--home', otherHome, 'init'], { env: { ...process.env, KAYAN_KEY_PREFIX: 'ALM1', KAYAN_REQUEST_PREFIX: 'ALMREQ1' } });
    expect(() => verifyKey(key, loadPublicKey(readFileSync(join(otherHome, 'public-key.pem'), 'utf8')))).toThrow();
  });
});
