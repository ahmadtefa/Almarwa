import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// الأنواع اللي بنطلبها من المتصفح: هو اللي بيفك الباركود، ومش كل جهاز بيدعم كل نوع.
const cameraScanFormats = <String>['ean_13', 'ean_8', 'upc_a', 'upc_e', 'code_128', 'code_39', 'itf', 'codabar', 'qr_code'];

/// لو المتصفح مش بيقول إيه اللي بيدعمه: أقل قايمة تغطي علب السوبرماركت والملصقات.
const cameraScanCoreFormats = <String>['ean_13', 'ean_8', 'upc_a', 'code_128'];

/// المتصفح بيرفض الـ BarcodeDetector كله لو فيه نوع واحد مش مدعوم على الجهاز،
/// فبنسأله عن المدعوم ونطلب ده بس — بترتيبنا، مش بترتيبه.
List<String> cameraFormatsToAsk(Iterable<String> supported) {
  final have = supported.toSet();
  return [for (final f in cameraScanFormats) if (have.contains(f)) f];
}

/// إطار القراءة: نص الصورة بعرض ٧٢٠ بيكسل بالكتير — أسرع وأثبت من الإطار الكامل.
/// بيرجّع [sx, sy, sw, sh, dw, dh]، وكله أصفار لو الفيديو لسه من غير مقاس.
List<int> cameraCaptureBox(int videoWidth, int videoHeight) {
  if (videoWidth <= 0 || videoHeight <= 0) return const [0, 0, 0, 0, 0, 0];
  const maxWidth = 720;
  final dw = videoWidth > maxWidth ? maxWidth : videoWidth;
  final scale = dw / videoWidth;
  var sh = (videoHeight * 0.45).round();
  if (sh < 1) sh = 1;
  if (sh > videoHeight) sh = videoHeight;
  var dh = (sh * scale).round();
  if (dh < 1) dh = 1;
  if (dh > sh) dh = sh;
  final sy = ((videoHeight - sh) / 2).round();
  return [0, sy, videoWidth, sh, dw, dh];
}

/// سطر صغير على شاشة الكاميرا يقول المسار وصل لإيه: كام إطار اتقرا، وكام محاولة نجحت،
/// وآخر اسم خطأ من المتصفح. من غيره أي فشل في القراءة كان بيتبلع في صمت.
String cameraDiagnosticsLine({required int frames, required int reads, required int notReady, String? lastError}) {
  final b = StringBuffer('إطارات: $frames · قراءات: $reads');
  if (notReady > 0) b.write(' · مش جاهزة: $notReady');
  if (lastError != null && lastError.isNotEmpty) b.write(' · آخر خطأ: $lastError');
  return b.toString();
}

/// آخر سطر تشخيص من محرك الكاميرا، وبيتعرض على شاشة الكاميرا وقت البيع.
final ValueNotifier<String?> scanDiagnostics = ValueNotifier<String?>(null);

/// محرك قراءة الباركود بالكاميرا. على الويندوز مفيش كاميرا في البرنامج: الكاشير بيمسح بالماسح زي ما هو.
abstract class CameraEngine {
  /// بيبدأ الكاميرا. بيرجّع سبب عربي واضح لو مش ممكن، أو null لو شغالة.
  Future<String?> start(void Function(String code) onCode);

  Future<void> stop();

  /// صورة الكاميرا الحية اللي بتتعرض جوه الشاشة.
  Widget preview();
}
