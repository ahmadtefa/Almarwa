import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'camera_scan_api.dart';

/// قراءة الباركود بكاميرا الموبايل في المتصفح.
///
/// المتصفح هو اللي بيفك الكود: بنستخدم BarcodeDetector (مدمج في Chrome على أندرويد وفي Safari 17+)،
/// فمفيش أي منطق باركود جديد عندنا: الكود اللي بيتقرا بيروح لنفس مسار الكاشير اللي الماسح بيروح له.
/// الكاميرا في المتصفح بتشتغل بس في سياق آمن (https أو localhost)، ولو مش متاح بنقول السبب والبديل.
@JS('BarcodeDetector')
extension type _Detector._(JSObject _) implements JSObject {
  external factory _Detector(JSAny options);
  external JSPromise<JSArray<_Detected>> detect(JSAny source);
}

extension type _Detected._(JSObject _) implements JSObject {
  external String get rawValue;
}

/// الأنواع اللي الماسح في المحل بيقراها: EAN/UPC للعلب، Code128 للملصقات، ITF للكراتين.
const _formats = <String>['ean_13', 'ean_8', 'upc_a', 'upc_e', 'code_128', 'code_39', 'itf', 'codabar', 'qr_code'];

/// اسم خطأ المتصفح كما هو (NotAllowedError, NotFoundError, NotReadableError…) عشان الرسالة تقول السبب الحقيقي.
String _errorName(Object e) {
  try {
    final o = e as JSObject;
    final n = o.getProperty('name'.toJS);
    if (n.isDefinedAndNotNull) {
      final s = (n as JSString).toDart;
      if (s.trim().isNotEmpty) return s.trim();
    }
  } catch (_) {
    // not a JS error: fall through to the Dart type
  }
  return e.runtimeType.toString();
}

bool get _secure => web.window.isSecureContext;

bool get _hasDetector => globalContext.has('BarcodeDetector');

/// سبب عربي جاهز لو الكاميرا مش ممكنة على الجهاز/المتصفح ده، أو null لو ينفع.
String? cameraBlockReason() {
  if (!_secure) return 'الكاميرا في المتصفح بتشتغل بس على اتصال آمن (https). افتح البرنامج بعنوان https أو استخدم الإدخال اليدوي.';
  if (!_hasDetector) return 'المتصفح ده مش بيعرف يقرا باركود من الكاميرا. جرّب Chrome على أندرويد أو Safari 17 أو أحدث، أو استخدم الإدخال اليدوي.';
  if (web.window.navigator.mediaDevices.isUndefinedOrNull) return 'المتصفح مش مسموح له يفتح الكاميرا. استخدم الإدخال اليدوي.';
  return null;
}

class WebCameraEngine implements CameraEngine {
  web.MediaStream? _stream;
  Timer? _poll;
  bool _registered = false;
  static const _viewType = 'almarwa-camera-preview';

  @override
  Future<String?> start(void Function(String code) onCode) async {
    final blocked = cameraBlockReason();
    if (blocked != null) return blocked;
    final video = web.HTMLVideoElement()
      ..autoplay = true
      ..muted = true
      ..setAttribute('playsinline', 'true')
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.objectFit = 'cover';
    if (!_registered) {
      ui_web.platformViewRegistry.registerViewFactory(_viewType, (int _) => video);
      _registered = true;
    }
    // الـ constraints قاموس جافاسكريبت زي ما هو، من غير أي تغليف: toJSBox على قيمة جافاسكريبت بيرمي
    // استثناء قبل ما المتصفح يشوف الطلب أصلاً، فكانت الكاميرا بتفشل من غير أي طلب إذن في أي متصفح.
    final constraints = web.MediaStreamConstraints(
      video: web.MediaTrackConstraints(facingMode: 'environment'.toJS),
    );
    try {
      final stream = await web.window.navigator.mediaDevices.getUserMedia(constraints).toDart;
      _stream = stream;
      video.srcObject = stream;
      try {
        await video.play().toDart;
      } catch (e) {
        // المتصفح رفض التشغيل مش رفض الكاميرا: الاسم بيفرق في التشخيص
        return 'مش قادر أشغّل صورة الكاميرا (${_errorName(e)}). اقفل الصفحة وافتحها تاني، أو استخدم الإدخال اليدوي.';
      }
    } catch (e) {
      // permission refused, no camera, a camera another app is holding, or bad constraints:
      // the browser's own error name goes in the message so the cause is known in one look
      final name = _errorName(e);
      final fix = name == 'NotAllowedError'
          ? 'افتح إذن الكاميرا للموقع من أيقونة القفل جنب العنوان: الأذونات → الكاميرا → سماح، وبعدها حدّث الصفحة.'
          : 'اسمح للمتصفح بالكاميرا من إعدادات الموقع، أو استخدم الإدخال اليدوي.';
      return 'مش قادر أفتح الكاميرا ($name). $fix';
    }
    final detector = _Detector({'formats': _formats}.jsify()!);
    var busy = false;
    _poll = Timer.periodic(const Duration(milliseconds: 350), (t) async {
      if (busy) return;
      busy = true;
      try {
        final found = await detector.detect(video).toDart;
        if (found.length > 0) {
          final code = found.toDart.first.rawValue.trim();
          if (code.isNotEmpty) { t.cancel(); onCode(code); }
        }
      } catch (_) {
        // a frame that cannot be read is normal: the next one will be
      } finally {
        busy = false;
      }
    });
    return null;
  }

  @override
  Future<void> stop() async {
    _poll?.cancel();
    _poll = null;
    _stream?.getTracks().toDart.forEach((t) => t.stop());
    _stream = null;
  }

  @override
  Widget preview() => HtmlElementView(viewType: _viewType);
}

Future<CameraEngine?> createCameraEngine() async => WebCameraEngine();

/// في المتصفح الزرار بيظهر دايماً، ولو الكاميرا مش ممكنة بنقول السبب والبديل اليدوي.
bool get cameraScanEnabled => true;

/// صوت قصير مع كل صنف اتسجل: نغمة من المتصفح نفسه، من غير أي ملف صوت أو مكتبة زيادة.
void cameraBeep() {
  try {
    final ctx = web.AudioContext();
    final osc = ctx.createOscillator();
    final gain = ctx.createGain();
    osc.type = 'sine';
    osc.frequency.value = 1320;
    gain.gain.value = 0.08;
    osc.connect(gain);
    gain.connect(ctx.destination);
    osc.start();
    osc.stop(ctx.currentTime + 0.07);
  } catch (_) {
    // a browser that refuses to make a sound must not stop a sale
  }
}
