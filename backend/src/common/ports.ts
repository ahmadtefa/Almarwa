import { createServer } from 'node:net';

/** True when nothing is listening on [port] (checked the way the server will bind: all addresses). */
export function isFree(port: number): Promise<boolean> {
  return new Promise(resolve => {
    const s = createServer();
    s.once('error', () => resolve(false));
    s.once('listening', () => s.close(() => resolve(true)));
    s.listen(port, '0.0.0.0');
  });
}

/** First free port in [start, start+count). Returns null when all are busy. */
export async function pickPort(start: number, count: number): Promise<number | null> {
  for (let p = start; p < start + count; p++) if (await isFree(p)) return p;
  return null;
}

export class PortError extends Error {}

/**
 * Resolves a service port. An explicit env value is honoured (and must be free);
 * otherwise the first free port from the default range is used.
 * Errors say what happened and how to fix it (Arabic).
 */
export async function resolvePort(opts: { name: string; envName: string; env?: string; start: number; count: number }): Promise<number> {
  if (opts.env) {
    const p = Number(opts.env);
    if (!Number.isInteger(p) || p < 1024 || p > 65535)
      throw new PortError(`قيمة ${opts.envName}="${opts.env}" مش رقم بورت صحيح. اكتب رقم من 1024 لحد 65535 أو امسح المتغير وسيب البرنامج يختار بورت فاضي.`);
    if (!(await isFree(p)))
      throw new PortError(`البورت ${p} (${opts.name}) مستخدم من برنامج تاني. امسح ${opts.envName} علشان البرنامج يختار بورت فاضي لوحده، أو اختار رقم تاني.`);
    return p;
  }
  const p = await pickPort(opts.start, opts.count);
  if (p === null)
    throw new PortError(`كل البورتات من ${opts.start} لحد ${opts.start + opts.count - 1} (${opts.name}) مستخدمة. اقفل البرامج الزيادة أو اعمل إعادة تشغيل للجهاز وشغّل المروه تاني، أو حدد بورت فاضي في ${opts.envName}.`);
  return p;
}
