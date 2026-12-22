import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// الأنواع اللي بنطلبها من المتصفح: هو اللي بيفك الباركود، ومش كل جهاز بيدعم كل نوع.
const cameraScanFormats = <String>['ean_13', 'ean_8', 'upc_a', 'upc_e', 'code_128', 'code_39', 'itf', 'codabar', 'qr_code', 'code_93', 'data_matrix', 'pdf417'];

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

/// Use the full frame, preserving aspect ratio and detail up to a 1920px long side.
/// The JS reader tries different regions of that frame, not just the centre.
List<int> cameraCaptureBox(int videoWidth, int videoHeight) {
  if (videoWidth <= 0 || videoHeight <= 0) return const [0, 0, 0, 0, 0, 0];
  final longest = videoWidth > videoHeight ? videoWidth : videoHeight;
  final scale = longest > 1920 ? 1920 / longest : 1.0;
  return [0, 0, videoWidth, videoHeight, (videoWidth * scale).round().clamp(1, videoWidth),
    (videoHeight * scale).round().clamp(1, videoHeight)];
}

const cameraConfirmWithin = Duration(milliseconds: 900);

/// Live diagnostics, only shown while the scan page is open.
class ScanDiagnostics {
  const ScanDiagnostics({
    this.formats = '',
    this.resolution = '',
    this.browser = '',
    this.lastResult,
    this.focus = '',
    this.attempts = 0,
    this.notReady = 0,
    this.reads = 0,
    this.reader = 'فيديو',
    this.frame = '',
    this.region = '',
    this.lastError,
    this.found = false,
  });

  /// الأنواع اللي المتصفح قبلها بالفعل (مش اللي طلبناها).
  final String formats;
  final String resolution, browser, focus;
  final String? lastResult;
  /// محاولات القراءة اللي اتنفذت.
  final int attempts;
  /// إطارات لسه مش جاهزة (الكاميرا بتفتح أو اتقفلت): مش خطأ.
  final int notReady;
  /// محاولات رجعت من غير خطأ.
  final int reads;
  /// من فين بنقرا: «فيديو» أو «canvas».
  final String reader;
  /// مقاس الإطار اللي بيتقرا فعلاً (عرض×ارتفاع) — رقم حقيقي من الجهاز، مش تقدير.
  final String frame;
  /// الحتة اللي بتتجرّب في الإطار ده: نص/فوق/وسط/تحت/مدوّر/معكوس.
  final String region;
  /// آخر اسم خطأ من المتصفح، زي NotSupportedError أو InvalidStateError.
  final String? lastError;
  /// The detector returned a value (not necessarily a confirmed sale line).
  final bool found;

  // LTR isolates keep resolution ('1280×720') and browser names in order in RTL.
  String _ltr(String value) => '\u2066$value\u2069';

  String get summary => 'الكاميرا ${_ltr(resolution.isEmpty ? '—' : resolution)} · قرأ $reads فريم'
      ' · آخر نتيجة: ${_ltr(lastResult ?? '—')}${browser.isEmpty ? '' : ' · ${_ltr(browser)}'}';

  /// Extra information in the diagnostics tooltip.
  String get line => 'أنواع: ${formats.isEmpty ? '—' : formats} · إطار: ${frame.isEmpty ? '—' : frame}'
      ' · محاولات: $attempts · قارئ: $reader${region.isEmpty ? '' : ' ($region)'} · آخر خطأ: ${lastError ?? '—'}';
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
