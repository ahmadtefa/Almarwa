import { ArgumentsHost, Catch, ExceptionFilter, HttpStatus } from '@nestjs/common';
import { NoActivityError } from './activity-context';

/** A database refusal of a link between two activities, or a call with no activity, answers in Arabic with the fix, never a bare 500. */
@Catch()
export class DbErrorsFilter implements ExceptionFilter {
  catch(e: any, host: ArgumentsHost) {
    const res = host.switchToHttp().getResponse();
    if (e?.getStatus && e?.getResponse) {
      const body = e.getResponse();
      return res.status(e.getStatus()).json(typeof body === 'string' ? { message: body } : body);
    }
    if (e instanceof NoActivityError) {
      const what = 'مفيش نشاط مفتوح.', fix = 'اختار النشاط من القائمة فوق، وبعدين جرّب تاني.';
      return res.status(HttpStatus.BAD_REQUEST).json({ message: `${what} ${fix}`, what, fix });
    }
    if (e?.code === 'P2003' || /foreign key/i.test(String(e?.message ?? ''))) {
      const what = 'الحاجة دي مش تابعة للنشاط المفتوح، أو مرتبطة بسجلات تانية.';
      const fix = 'اتأكد إنك فاتح النشاط الصح من القائمة فوق، وإن الصنف أو العميل أو التصنيف من نفس النشاط، وجرّب تاني.';
      return res.status(HttpStatus.BAD_REQUEST).json({ message: `${what} ${fix}`, what, fix });
    }
    if (e?.type === 'entity.too.large' || e?.status === 413 || e?.statusCode === 413) {
      const what = 'الطلب أكبر من المسموح.', fix = 'ملف نسخة احتياطية كبير بيترفع من شاشة النسخ الاحتياطي. أي حاجة تانية لازم تكون أصغر من 5 ميجا.';
      return res.status(HttpStatus.PAYLOAD_TOO_LARGE).json({ message: `${what} ${fix}`, what, fix });
    }
    if (e?.code === 'P2025') {
      const what = 'السجل ده مش موجود في النشاط المفتوح.', fix = 'اتأكد إنك فاتح النشاط الصح من القائمة فوق، وحدّث الصفحة وجرّب تاني.';
      return res.status(HttpStatus.NOT_FOUND).json({ message: `${what} ${fix}`, what, fix });
    }
    console.error(e);
    return res.status(HttpStatus.INTERNAL_SERVER_ERROR).json({ statusCode: 500, message: 'Internal server error' });
  }
}
