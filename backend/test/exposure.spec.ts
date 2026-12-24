import { planExposure, isPrivateAddress, publicAddresses } from '../src/common/exposure';

/** حارس الإتاحة: البرنامج ما يبقاش مفتوح على الإنترنت، واللان يبقى بقرار مكتوب. */
describe('network exposure guard', () => {
  const homeNet = { eth0: [{ address: '192.168.1.20', internal: false, family: 'IPv4' } as any] };
  const publicNet = { eth0: [
    { address: '192.168.1.20', internal: false, family: 'IPv4' } as any,
    { address: '41.33.10.7', internal: false, family: 'IPv4' } as any,
  ] };

  it('the default is the shop network, and it says so out loud', () => {
    const p = planExposure('lan', homeNet as any);
    expect(p.mode).toBe('lan');
    expect(p.host).toBe('0.0.0.0');
    expect(p.refusedPublic).toBe(false);
    expect(p.lines.join(' ')).toContain('شبكة المحل');
    expect(p.lines.join(' ')).toContain('مفيش وصول من الإنترنت');
  });

  it('«local» closes it to this PC only', () => {
    const p = planExposure('local', homeNet as any);
    expect(p.mode).toBe('local');
    expect(p.host).toBe('127.0.0.1');
    expect(p.lines.join(' ')).toContain('الجهاز ده بس');
  });

  it('a machine with a public address is refused public exposure and falls back to this PC', () => {
    expect(publicAddresses(publicNet as any)).toEqual(['41.33.10.7']);
    const p = planExposure('lan', publicNet as any);
    expect(p.mode).toBe('local');
    expect(p.host).toBe('127.0.0.1');
    expect(p.refusedPublic).toBe(true);
    expect(p.lines.join(' ')).toContain('41.33.10.7');
    expect(p.lines.join(' ')).toContain('مش هيتاح على الإنترنت');
  });

  it('private addresses are recognised, public ones are not', () => {
    for (const a of ['127.0.0.1', '10.1.2.3', '172.16.5.4', '172.31.9.9', '192.168.0.5', '169.254.1.1', '::1', 'fe80::1', 'fd00::5'])
      expect(isPrivateAddress(a)).toBe(true);
    for (const a of ['41.33.10.7', '8.8.8.8', '172.32.0.1', '172.15.0.1', ''])
      expect(isPrivateAddress(a)).toBe(false);
  });
});
