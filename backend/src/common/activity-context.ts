import { AsyncLocalStorage } from 'node:async_hooks';

/** The activity every query of this request belongs to. Set once per request from the app's switcher. */
const store = new AsyncLocalStorage<{ activityId: number }>();

export function runInActivity<T>(activityId: number, fn: () => T): T {
  return store.run({ activityId }, fn);
}

/** The activity of the request being handled, or null when there is none (startup, cron, a bad caller). */
export function activityIdOrNull(): number | null {
  return store.getStore()?.activityId ?? testDefault;
}

/** TEST HARNESS ONLY: the jest setup file calls this so old specs can touch the db directly. A test in test/activities.spec.ts
 *  checks that no file under src/ calls it, and clears it to prove writes fail closed. */
let testDefault: number | null = null;
export function __testOnlySetDefaultActivity(id: number | null) { testDefault = id; }

export class NoActivityError extends Error {
  constructor() {
    super('مفيش نشاط مفتوح. اختار النشاط من القائمة فوق، وبعدين جرّب تاني.');
    this.name = 'NoActivityError';
  }
}

/** The activity of the current request. Throws when a write or a read has no activity: never falls back to the first one. */
export function activityId(): number {
  const id = activityIdOrNull();
  if (!id) throw new NoActivityError();
  return id;
}
