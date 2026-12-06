import { PairedText } from './paired-texts';

/**
 * Whether this till is paired with an office, readable from inside a
 * transaction. Paired means both the server and the device are known (409 row
 * 73): a device sells offline, but never while it is not paired.
 */
export async function isPaired(db: any): Promise<boolean> {
  const rows = await db.setting.findMany({ where: { key: { in: ['kayanServer', 'kayanDevice'] } }, select: { key: true, value: true } });
  const map = new Map<string, string>(rows.map((r: any) => [r.key, r.value]));
  return (map.get('kayanServer') ?? '') !== '' && (map.get('kayanDevice') ?? '') !== '';
}

/** The words the paired till refuses a sale with, or null when standalone. */
export async function saleRefusal(db: any): Promise<{ problem: string; fix: string } | null> {
  if (!(await isPaired(db))) return null;
  const revoked = await db.setting.findUnique({ where: { key: 'kayanDeviceRevoked' } });
  if (!revoked?.value) return null;
  const [problem, fix] = PairedText.deviceNotPaired.split('\n').map((line) => line.replace(/^(المشكلة|طريقة التصحيح): /, ''));
  return { problem, fix };
}
