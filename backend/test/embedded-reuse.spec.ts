import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { runningPostmaster } from '../src/embedded';

/**
 * After an upgrade the previous install's database can still be running on the data folder. Starting a second one
 * there always fails and leaves the shop with no server, so the server has to attach to the running one instead.
 * These cover how that running database is recognised, and that a stale or damaged pid file is never mistaken for one.
 */
describe('a database left running by the previous install', () => {
  let dir: string;
  let pgDir: string;
  beforeEach(() => {
    dir = mkdtempSync(join(tmpdir(), 'almarwa-pg-'));
    pgDir = join(dir, 'pgdata');
    mkdirSync(pgDir, { recursive: true });
  });
  afterEach(() => rmSync(dir, { recursive: true, force: true }));

  // postmaster.pid: pid, data folder, start time, port, socket folder, listen address, shared memory key
  const writePid = (pid: number, port: number) =>
    writeFileSync(join(pgDir, 'postmaster.pid'), [String(pid), pgDir, '1700000000', String(port), '', 'localhost', '1234567'].join('\n'));

  it('finds the running database and its port', () => {
    writePid(process.pid, 55432);
    expect(runningPostmaster(pgDir)).toEqual({ pid: process.pid, port: 55432 });
  });

  it('ignores a pid file whose process is gone', () => {
    writePid(2147483647, 55432);
    expect(runningPostmaster(pgDir)).toBeNull();
  });

  it('ignores a data folder that was never started', () => {
    expect(runningPostmaster(pgDir)).toBeNull();
  });

  it('ignores a damaged pid file', () => {
    writeFileSync(join(pgDir, 'postmaster.pid'), 'not a pid file');
    expect(runningPostmaster(pgDir)).toBeNull();
  });

  it('ignores a port that is not a usable database port', () => {
    writePid(process.pid, 80);
    expect(runningPostmaster(pgDir)).toBeNull();
  });
});
