/** Read when the module starts, not when this file loads: the installer writes the per-install secret before the server starts, after the imports ran. Outside dev and test a missing secret stops the server instead of signing with a known one. */
export function jwtSecret(env: NodeJS.ProcessEnv = process.env): string {
  if (env.JWT_SECRET) return env.JWT_SECRET;
  if (env.NODE_ENV === 'development' || env.NODE_ENV === 'test') return 'dev-only-change-me';
  throw new Error('JWT_SECRET غير موجود: لا يمكن تشغيل السيرفر بمفتاح توقيع افتراضي. (JWT_SECRET is not set; refusing to sign sessions with a default key.)');
}
