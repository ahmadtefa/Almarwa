/**
 * A request that came from this same PC. Node reports a Windows/dual-stack client as ::ffff:127.0.0.1, so the
 * IPv4-mapped form counts as local too; everything else is another device on the network.
 */
export function isLocalAddress(addr?: string | null): boolean {
  const a = String(addr ?? '').replace(/^::ffff:/i, '').trim().toLowerCase();
  return a === '127.0.0.1' || a === '::1' || a === 'localhost';
}

/** A request as Node hands it over: the socket peer, and the headers a proxy adds. */
export interface AddressedRequest {
  socket?: { remoteAddress?: string };
  ip?: string;
  headers?: Record<string, any>;
}

/**
 * The headers a tunnel puts in front of the real caller. They mean nothing when the request came
 * straight off the network (anyone can type them), so they are read only when the peer is this
 * PC - which is where `cloudflared` (or any other reverse proxy) connects from.
 */
function proxiedClient(req?: AddressedRequest): string {
  if (!isLocalAddress(req?.socket?.remoteAddress ?? req?.ip)) return '';
  const h = req?.headers ?? {};
  const cf = String(h['cf-connecting-ip'] ?? '').trim();
  if (cf) return cf;
  const xf = String(h['x-forwarded-for'] ?? '').split(',')[0].trim();
  return xf;
}

/** The caller's address: the tunnel's client when one is in front, otherwise the socket peer. */
export function clientAddress(req?: AddressedRequest): string {
  const proxied = proxiedClient(req);
  if (proxied) return proxied;
  const peer = String(req?.socket?.remoteAddress ?? req?.ip ?? '').trim();
  return peer || 'local';
}

/**
 * True only for a request that really came from this PC and did NOT come through a tunnel.
 *
 * This is the difference the shop cares about: `isLocalAddress` alone says "127.0.0.1", and a
 * Cloudflare Tunnel makes every request from the internet look exactly like that. A request
 * carrying a proxy's client header is treated as remote, so the first-run lockdown (no network
 * sign-in while the owner still has the shipped password) cannot be walked around by a tunnel.
 */
export function isLocalRequest(req?: AddressedRequest): boolean {
  if (!isLocalAddress(req?.socket?.remoteAddress ?? req?.ip)) return false;
  return proxiedClient(req) === '';
}
