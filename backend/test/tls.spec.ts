import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { findTls, lanAddress } from '../src/tls';

/** الشهادة بتتقرا من الإعدادات لو الاتنين موجودين، ولو ناقص واحد البرنامج بيكمّل على http. */
describe('the https certificate', () => {
  let dir = '';
  const cert = () => join(dir, 'server.crt');
  const key = () => join(dir, 'server.key');
  beforeEach(() => { dir = mkdtempSync(join(tmpdir(), 'almarwa-tls-')); });
  afterEach(() => { try { rmSync(dir, { recursive: true, force: true }); } catch { /* nothing to clean */ } });

  it('reads the pair from the settings when both files are there', () => {
    writeFileSync(cert(), 'CERT-PEM');
    writeFileSync(key(), 'KEY-PEM');
    const tls = findTls({ ALMARWA_TLS_CERT: cert(), ALMARWA_TLS_KEY: key() }, '/nonexistent');
    expect(tls).not.toBeNull();
    expect(tls!.cert.toString()).toBe('CERT-PEM');
    expect(tls!.key.toString()).toBe('KEY-PEM');
  });

  it('half a pair is not a certificate: it stays on http', () => {
    writeFileSync(cert(), 'CERT-PEM');
    expect(findTls({ ALMARWA_TLS_CERT: cert(), ALMARWA_TLS_KEY: key() }, '/nonexistent')).toBeNull();
    expect(findTls({ ALMARWA_TLS_KEY: key() }, '/nonexistent')).toBeNull();
  });

  it('nothing set: http as it always was', () => {
    expect(findTls({}, '/nonexistent')).toBeNull();
  });

  it('finds the pair in the shop data folder: .almarwa/certs', () => {
    const { mkdirSync } = require('node:fs');
    mkdirSync(join(dir, 'certs'), { recursive: true });
    writeFileSync(join(dir, 'certs', 'server.crt'), 'C3');
    writeFileSync(join(dir, 'certs', 'server.key'), 'K3');
    const tls = findTls({ ALMARWA_DATA: dir }, '/nonexistent');
    expect(tls?.cert.toString()).toBe('C3');
    expect(tls?.key.toString()).toBe('K3');
  });

  it('knows the local network address the phone should open', () => {
    const lan = lanAddress();
    // على جهاز فيه شبكة بيرجّع عنوان IPv4، وغير كده بيرجّع null بدل ما يرمي
    expect(lan === null || /^\d+\.\d+\.\d+\.\d+$/.test(lan)).toBe(true);
  });

  it('finds certs/server.crt and certs/server.key next to the server', () => {
    // dist/../.. = the server folder, and certs lives beside it
    const server = mkdtempSync(join(tmpdir(), 'almarwa-srv-'));
    try {
      const { mkdirSync } = require('node:fs');
      mkdirSync(join(server, 'certs'), { recursive: true });
      writeFileSync(join(server, 'certs', 'server.crt'), 'C2');
      writeFileSync(join(server, 'certs', 'server.key'), 'K2');
      const tls = findTls({}, join(server, 'backend', 'dist'));
      expect(tls?.cert.toString()).toBe('C2');
    } finally { try { rmSync(server, { recursive: true, force: true }); } catch { /* ignore */ } }
  });
});
