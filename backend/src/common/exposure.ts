import { networkInterfaces } from 'node:os';

/**
 * الإتاحة: البرنامج مالوش لازمة يبقى مفتوح على الإنترنت. القاعدة:
 *  - «محلي» (local): بيسمع على 127.0.0.1 بس — مفيش جهاز تاني يوصل، وكاميرا الموبايل بتتقفل.
 *  - «شبكة المحل» (lan، الافتراضي): بيسمع على كل الواجهات، وده اللي بيخلي الموبايل والتابلت يوصلوا.
 *  - لو الجهاز نفسه واخد عنوان عام (مش عنوان شبكة داخلية)، الإتاحة العامة بتترفض والبرنامج بيرجع للمحلي،
 *    لأن عنوان عام معناه إن أي حد على الإنترنت يقدر يحاول يدخل.
 * الإعداد بيتقري من settings («networkExposure»)، ولو مش موجود بنستخدم الافتراضي.
 */
export type ExposureMode = 'local' | 'lan';
export type ExposurePlan = { mode: ExposureMode; host: string; lines: string[]; refusedPublic: boolean };

export function isPrivateAddress(addr: string): boolean {
  const a = addr.trim();
  if (!a) return false;
  if (a === '::1' || a.startsWith('127.')) return true;
  if (a.startsWith('10.')) return true;
  if (a.startsWith('192.168.')) return true;
  if (a.startsWith('169.254.')) return true;
  const m = /^172\.(\d{1,3})\./.exec(a);
  if (m && Number(m[1]) >= 16 && Number(m[1]) <= 31) return true;
  if (/^f[cd]/i.test(a)) return true; // IPv6 unique-local
  if (/^fe80:/i.test(a)) return true;
  return false;
}

/** كل العناوين اللي الجهاز واخدها (غير الداخلية) — لو فيه واحد عام، الإتاحة العامة بتترفض. */
export function publicAddresses(ifaces = networkInterfaces()): string[] {
  const out: string[] = [];
  for (const list of Object.values(ifaces)) for (const i of list ?? []) {
    if (i.internal) continue;
    const a = i.address;
    const v4 = a.includes('.');
    if (v4 && !isPrivateAddress(a)) out.push(a);
  }
  return out;
}

/**
 * بيحدد البرنامج يسمع فين، وبيرجّع السطور اللي تتكتب في اللوج بصيغة مفهومة لصاحب المحل.
 * مفيش رفض صامت: كل قرار بيتكتب في سطر.
 */
export function planExposure(stored: string | null | undefined, ifaces = networkInterfaces()): ExposurePlan {
  const wanted: ExposureMode = stored === 'local' ? 'local' : 'lan';
  const publics = publicAddresses(ifaces);
  if (wanted === 'local')
    return { mode: 'local', host: '127.0.0.1', refusedPublic: false,
      lines: ['البرنامج مقفول على الجهاز ده بس (إعداد «الإتاحة» = محلي): مفيش موبايل ولا تابلت هيوصل. لو محتاجهم، افتح «الإتاحة على شبكة المحل» من الإعدادات.'] };
  if (publics.length > 0)
    return { mode: 'local', host: '127.0.0.1', refusedPublic: true,
      lines: [`الجهاز ده واخد عنوان عام (${publics.join('، ')}). البرنامج مش هيتاح على الإنترنت: بيسمع على الجهاز ده بس.`,
        'لو المحل محتاج الموبايل يوصل، خلي الجهاز على شبكة داخلية (راوتر المحل) من غير عنوان عام.'] };
  return { mode: 'lan', host: '0.0.0.0', refusedPublic: false,
    lines: ['البرنامج متاح لأي جهاز على شبكة المحل (الموبايل والتابلت). مفيش وصول من الإنترنت.',
      'لو مش محتاج الموبايل، اقفله من الإعدادات: «الإتاحة» = محلي.'] };
}
