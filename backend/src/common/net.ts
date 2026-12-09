/**
 * A request that came from this same PC. Node reports a Windows/dual-stack client as ::ffff:127.0.0.1, so the
 * IPv4-mapped form counts as local too; everything else is another device on the network.
 */
export function isLocalAddress(addr?: string | null): boolean {
  const a = String(addr ?? '').replace(/^::ffff:/i, '').trim().toLowerCase();
  return a === '127.0.0.1' || a === '::1' || a === 'localhost';
}
