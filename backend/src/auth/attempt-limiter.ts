/**
 * Counts failed sign-in attempts per key and locks the key for a while after
 * too many. In memory on purpose: a restart forgets it, which only ever helps
 * the shop's own people, and the server is one process per core with the
 * attempts of one till landing on the same worker.
 */
export class AttemptLimiter {
  private readonly entries = new Map<string, { n: number; first: number; until: number }>();

  constructor(
    private readonly max = 5,
    private readonly lockMs = 5 * 60_000,
    private readonly windowMs = 10 * 60_000,
  ) {}

  /** Milliseconds left on the lock, or 0 when the key may try. */
  lockedFor(key: string, now = Date.now()): number {
    const e = this.entries.get(key);
    return e && e.until > now ? e.until - now : 0;
  }

  fail(key: string, now = Date.now()): void {
    const old = this.entries.get(key);
    const fresh = !old || (old.until === 0 && now - old.first > this.windowMs) || (old.until !== 0 && old.until <= now);
    const n = (fresh ? 0 : old!.n) + 1;
    const first = fresh ? now : old!.first;
    this.entries.set(key, n >= this.max ? { n, first, until: now + this.lockMs } : { n, first, until: 0 });
    if (this.entries.size > 5000) for (const [k, v] of this.entries) if (v.until <= now && now - v.first > this.windowMs) this.entries.delete(k);
  }

  clear(key: string): void { this.entries.delete(key); }
}
