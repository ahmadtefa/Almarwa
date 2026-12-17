import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// الأنواع اللي بنطلبها من المتصفح: هو اللي بيفك الباركود، ومش كل جهاز بيدعم كل نوع.
const cameraScanFormats = <String>['ean_13', 'ean_8', 'upc_a', 'upc_e', 'code_128', 'code_39', 'itf', 'codabar', 'qr_code'];

/// نوع واحد مش مدعوم على الجهاز بيخلي المتصفح يرفض الـ BarcodeDetector كله، فبننزل بالطلب
/// لحد ما يقبل: كل الأنواع، وبعدها أنواع العلب والملصقات، وبعدها EAN وCode128، وأخيرًا EAN-13 لوحده.
const cameraFormatLadder = <List<String>>[
  cameraScanFormats,
  ['ean_13', 'ean_8', 'code_128', 'code_39', 'itf', 'qr_code'],
  ['ean_13', 'code_128'],
  ['ean_13'],
];

/// الأنواع اللي المتصفح قال إنه بيدعمها، بترتيبنا مش بترتيبه.
List<String> cameraFormatsToAsk(Iterable<String> supported) {
  final have = supported.toSet();
  return [for (final f in cameraScanFormats) if (have.contains(f)) f];
}

/// إطار القراءة: نص الصورة بعرض ٧٢٠ بيكسل بالكتير، أسرع وأثبت من الإطار الكامل.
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

/// حالة مسار القراءة كما هي على الشاشة: بتظهر في شريط صغير لو لسه مفيش قراءة بعد ٥ ثواني،
/// وبتختفي أول ما يقرا. من غيرها أي فشل في القراءة كان بيتبلع في صمت.
class ScanDiagnostics {
  const ScanDiagnostics({
    this.formats = '',
    this.attempts = 0,
    this.notReady = 0,
    this.reads = 0,
    this.reader = 'فيديو',
    this.lastError,
    this.found = false,
  });

  /// الأنواع اللي المتصفح قبلها بالفعل (مش اللي طلبناها).
  final String formats;
  /// محاولات القراءة اللي اتنفذت.
  final int attempts;
  /// إطارات لسه مش جاهزة (الكاميرا بتفتح أو اتقفلت): مش خطأ.
  final int notReady;
  /// محاولات رجعت من غير خطأ.
  final int reads;
  /// من فين بنقرا: «فيديو» أو «canvas».
  final String reader;
  /// آخر اسم خطأ من المتصفح، زي NotSupportedError أو InvalidStateError.
  final String? lastError;
  /// اتقرا باركود خلاص: الشريط بيختفي.
  final bool found;

  /// السطر اللي بيتعرض على الشاشة.
  String get line => 'أنواع: ${formats.isEmpty ? '—' : formats} · محاولات: $attempts · قارئ: $reader · آخر خطأ: ${lastError ?? '—'}';
}

/// آخر حالة من محرك الكاميرا، وبتتعرض في شريط التشخيص على شاشة الكاميرا.
final ValueNotifier<ScanDiagnostics?> scanDiagnostics = ValueNotifier<ScanDiagnostics?>(null);

/// محرك قراءة الباركود بالكاميرا. على الويندوز مفيش كاميرا في البرنامج: الكاشير بيمسح بالماسح زي ما هو.
abstract class CameraEngine {
  /// بيبدأ الكاميرا. بيرجّع سبب عربي واضح لو مش ممكن، أو null لو شغالة.
  Future<String?> start(void Function(String code) onCode);

  Future<void> stop();

  /// صورة الكاميرا الحية اللي بتتعرض جوه الشاشة.
  Widget preview();
}
