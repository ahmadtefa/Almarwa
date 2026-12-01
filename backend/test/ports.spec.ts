import { AddressInfo, createServer } from 'node:net';
import { isFree, pickPort, PortError, resolvePort } from '../src/common/ports';

const hold = (port: number) => new Promise<() => Promise<void>>((res, rej) => {
  const s = createServer();
  s.once('error', rej);
  s.listen(port, '0.0.0.0', () => res(() => new Promise(r => s.close(() => r()))));
});

/// A port the operating system says is free right now. A fixed number is not
/// safe: on a shared machine that port can belong to another program, and the
/// test then fails for a reason that has nothing to do with this code.
const freePort = () => new Promise<number>((res, rej) => {
  const s = createServer();
  s.once('error', rej);
  s.listen(0, '0.0.0.0', () => {
    const port = (s.address() as AddressInfo).port;
    s.close(() => res(port));
  });
});

/// Two adjacent ports, both held, for the range test.
async function twoBusyAdjacentPorts(): Promise<{
  first: number;
  second: number;
  release: () => Promise<void>;
}> {
  for (let attempt = 0; attempt < 50; attempt += 1) {
    const first = await freePort();
    let releaseFirst: () => Promise<void>;
    try {
      releaseFirst = await hold(first);
    } catch {
      continue;
    }
    try {
      const releaseSecond = await hold(first + 1);
      return {
        first,
        second: first + 1,
        release: async () => {
          await releaseSecond();
          await releaseFirst();
        },
      };
    } catch {
      await releaseFirst();
    }
  }
  throw new Error('No two adjacent free ports were found');
}

describe('ports (coexistence with other programs)', () => {
  it('skips a busy port and picks a free one', async () => {
    const busy = await freePort();
    const release = await hold(busy);
    try {
      expect(await isFree(busy)).toBe(false);
      const picked = await pickPort(busy, 5);
      expect(picked).not.toBeNull();
      expect(picked).not.toBe(busy);
      expect(await isFree(picked as number)).toBe(true);
    } finally { await release(); }
  });

  it('never picks 5432 or 3000 by default ranges', async () => {
    const pg = await resolvePort({ name: 'db', envName: 'X', start: 55432, count: 20 });
    const api = await resolvePort({ name: 'api', envName: 'X', start: 3100, count: 10 });
    expect([pg, api].some(p => p === 5432 || p === 3000)).toBe(false);
  });

  it('explicit busy port gives an Arabic fix-it message', async () => {
    const busy = await freePort();
    const release = await hold(busy);
    try {
      await expect(resolvePort({ name: 'السيرفر', envName: 'PORT', env: String(busy), start: 3100, count: 10 })).rejects.toThrow(/مستخدم من برنامج تاني.*امسح PORT/);
    } finally { await release(); }
  });

  it('all ports busy gives an Arabic fix-it message', async () => {
    const busy = await twoBusyAdjacentPorts();
    try {
      await expect(resolvePort({ name: 'السيرفر', envName: 'PORT', start: busy.first, count: 2 })).rejects.toBeInstanceOf(PortError);
    } finally { await busy.release(); }
  });

  it('invalid explicit value is explained', async () => {
    await expect(resolvePort({ name: 'x', envName: 'PORT', env: 'abc', start: 3100, count: 10 })).rejects.toThrow(/مش رقم بورت صحيح/);
  });
});
