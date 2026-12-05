import { AttemptLimiter } from '../src/auth/attempt-limiter';
import { jwtSecret } from '../src/app.module';

describe('AttemptLimiter', () => {
  it('locks a key after the maximum number of failures and frees it after the lock time', () => {
    const l = new AttemptLimiter(5, 5 * 60_000);
    for (let i = 0; i < 4; i++) l.fail('a', 0);
    expect(l.lockedFor('a', 1)).toBe(0);
    l.fail('a', 1);
    expect(l.lockedFor('a', 2)).toBeGreaterThan(0);
    expect(l.lockedFor('b', 2)).toBe(0);
    expect(l.lockedFor('a', 5 * 60_000 + 10)).toBe(0);
  });

  it('forgets old failures: four now and one an hour later is not a lock', () => {
    const l = new AttemptLimiter(5, 5 * 60_000, 10 * 60_000);
    for (let i = 0; i < 4; i++) l.fail('a', 0);
    l.fail('a', 60 * 60_000);
    expect(l.lockedFor('a', 60 * 60_000 + 1)).toBe(0);
  });

  it('a good sign-in clears the count', () => {
    const l = new AttemptLimiter(2, 60_000);
    l.fail('a', 0); l.clear('a'); l.fail('a', 1);
    expect(l.lockedFor('a', 2)).toBe(0);
  });
});

describe('the signing secret', () => {
  it('uses JWT_SECRET when there is one', () => {
    expect(jwtSecret({ JWT_SECRET: 'abc' } as any)).toBe('abc');
    expect(jwtSecret({ JWT_SECRET: 'abc', NODE_ENV: 'production' } as any)).toBe('abc');
  });
  it('allows the dev fallback only in development and test', () => {
    expect(jwtSecret({ NODE_ENV: 'test' } as any)).toBe('dev-only-change-me');
    expect(jwtSecret({ NODE_ENV: 'development' } as any)).toBe('dev-only-change-me');
  });
  it('refuses to start anywhere else without a secret', () => {
    expect(() => jwtSecret({ NODE_ENV: 'production' } as any)).toThrow(/JWT_SECRET/);
    expect(() => jwtSecret({} as any)).toThrow(/JWT_SECRET/);
  });
});
