import { createServer } from 'node:net';
import { isFree, pickPort, PortError, resolvePort } from '../src/common/ports';

const hold = (port: number) => new Promise<() => Promise<void>>(res => {
  const s = createServer().listen(port, '0.0.0.0', () => res(() => new Promise(r => s.close(() => r()))));
});

describe('ports (coexistence with other programs)', () => {
  it('skips a busy port and picks the next free one', async () => {
    const release = await hold(39100);
    try {
      expect(await isFree(39100)).toBe(false);
      expect(await pickPort(39100, 5)).toBe(39101);
    } finally { await release(); }
  });

  it('never picks 5432 or 3000 by default ranges', async () => {
    const pg = await resolvePort({ name: 'db', envName: 'X', start: 55432, count: 20 });
    const api = await resolvePort({ name: 'api', envName: 'X', start: 3100, count: 10 });
    expect([pg, api].some(p => p === 5432 || p === 3000)).toBe(false);
  });

  it('explicit busy port gives an Arabic fix-it message', async () => {
    const release = await hold(39200);
    try {
      await expect(resolvePort({ name: 'السيرفر', envName: 'PORT', env: '39200', start: 3100, count: 10 })).rejects.toThrow(/مستخدم من برنامج تاني.*امسح PORT/);
    } finally { await release(); }
  });

  it('all ports busy gives an Arabic fix-it message', async () => {
    const r1 = await hold(39300), r2 = await hold(39301);
    try {
      await expect(resolvePort({ name: 'السيرفر', envName: 'PORT', start: 39300, count: 2 })).rejects.toBeInstanceOf(PortError);
    } finally { await r1(); await r2(); }
  });

  it('invalid explicit value is explained', async () => {
    await expect(resolvePort({ name: 'x', envName: 'PORT', env: 'abc', start: 3100, count: 10 })).rejects.toThrow(/مش رقم بورت صحيح/);
  });
});
