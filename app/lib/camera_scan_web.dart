import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'camera_scan_api.dart';

/// قراءة الباركود بكاميرا الموبايل في المتصفح.
///
/// مسارين: BarcodeDetector بتاع المتصفح (أسرع، ومدمج في Chrome على أندرويد وفي Safari 17+)،
/// وZXing المضمّنة عندنا في الجافاسكريبت كمسار احتياطي بيشتغل لو المتصفح مش بيفك الأنواع اللي
/// عندنا أو مش بيرجّع نتيجة. الاتنين بيرجّعوا لنفس مسار الكاشير: مفيش أي منطق باركود جديد هنا.
/// الكاميرا في المتصفح بتشتغل بس في سياق آمن (https أو localhost)، ولو مش متاح بنقول السبب والبديل.
@JS('BarcodeDetector')
extension type _Detector._(JSObject _) implements JSObject {
  external factory _Detector(JSAny options);

  /// الأنواع اللي المتصفح بيفكها على الجهاز ده. بنسأله قبل ما نبني الـ detector، وننزل بالطلب
  /// لو رفض: نوع واحد مش مدعوم بيخلي المتصفح يرفض التكوين كله، وساعتها مفيش قراءة خالص.
  external static JSPromise<JSArray<JSString>> getSupportedFormats();

  external JSPromise<JSArray<_Detected>> detect(JSAny source);
}

extension type _Detected._(JSObject _) implements JSObject {
  external String get rawValue;
}

/// الجسر لملف almarwa_scan.js اللي جنب البرنامج: ZXing مضمّنة محليًا، من غير إنترنت.
@JS('almarwaScan')
extension type _JsScan._(JSObject _) implements JSObject {
  external static bool available();
  external static JSAny? decode(JSObject imageData, int attempt);
}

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

/// مسار ZXing موجود لو الملفين اتحمّلوا. لو المتصفح مش لاقيهم، بنكمل بالـ native بس.
bool get _jsScanAvailable {
  try {
    return _JsScan.available();
  } catch (_) {
    return false;
  }
}

/// سبب عربي جاهز لو الكاميرا مش ممكنة على الجهاز/المتصفح ده، أو null لو ينفع.
String? cameraBlockReason() {
  if (!_secure) return 'الكاميرا في المتصفح بتشتغل بس على اتصال آمن (https). افتح البرنامج بعنوان https أو استخدم الإدخال اليدوي.';
  if (!_hasDetector && !_jsScanAvailable) return 'المتصفح ده مش بيعرف يقرا باركود من الكاميرا. جرّب Chrome على أندرويد أو Safari 17 أو أحدث، أو استخدم الإدخال اليدوي.';
  if (web.window.navigator.mediaDevices.isUndefinedOrNull) return 'المتصفح مش مسموح له يفتح الكاميرا. استخدم الإدخال اليدوي.';
  return null;
}

class WebCameraEngine implements CameraEngine {
  web.MediaStream? _stream;
  Timer? _poll;
  bool _registered = false;
  String? _detectorError;
  String _acceptedFormats = '';
  static const _viewType = 'almarwa-camera-preview';

  /// الأنواع اللي المتصفح قال إنه بيدعمها، أو قايمة فاضية لو مش بيقول.
  Future<List<String>> _formatsToAsk() async {
    try {
      final res = await _Detector.getSupportedFormats().toDart;
      return cameraFormatsToAsk(res.toDart.map((s) => s.toDart));
    } catch (_) {
      return const [];
    }
  }

  /// بناء الـ detector: بنجرّب المدعوم الأول لو المتصفح قاله، وبعدها بننزل بسلّم الأنواع
  /// لحد ما يقبل. أي فشل بيتسجل باسمه عشان يظهر في شريط التشخيص بدل ما يتبلع.
  Future<_Detector?> _makeDetector() async {
    if (!_hasDetector) {
      _detectorError = 'مفيش BarcodeDetector';
      return null;
    }
    final supported = await _formatsToAsk();
    final tries = <List<String>>[
      if (supported.isNotEmpty) supported,
      ...cameraFormatLadder,
    ];
    final seen = <String>{};
    for (final formats in tries) {
      if (formats.isEmpty) continue;
      if (!seen.add(formats.join(','))) continue; // نفس القايمة مرتين مش هنعيدها
      try {
        final detector = _Detector({'formats': formats}.jsify()!);
        _acceptedFormats = formats.join(', ');
        return detector;
      } catch (e) {
        _detectorError = _errorName(e);
      }
    }
    return null;
  }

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
      ..style.objectFit = 'cover'
      // Flutter بتحط العنصر جوه حاوية من غير مقاس في بعض الحالات، والفيديو بيطلع أسود:
      // التثبيت المطلق ده بيخلي الصورة تملأ الشاشة على الموبايل.
      ..style.position = 'absolute'
      ..style.left = '0'
      ..style.top = '0';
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
    // الكاميرا فتحت. مسارين: الـ native لو اتبنى، وZXing الاحتياطية لو موجودة.
    final native = await _makeDetector();
    final canvas = web.HTMLCanvasElement();
    final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D?;
    final jsOk = _jsScanAvailable && ctx != null;
    if (native == null && !jsOk) {
      await stop();
      final why = _detectorError == null ? '' : ' (${_detectorError!})';
      return 'المتصفح فتح الكاميرا بس مش قادر يقرا باركود منها$why. استخدم الإدخال اليدوي أو الماسح.';
    }
    // بنبدأ بالـ native. لو مفيش نتيجة خلال ثانيتين، بنحوّل لـ ZXing على نفس إطارات الفيديو.
    // وفي مسار الـ native نفسه: الفيديو الأول، ولو بيرمي/مش بيجيب حاجة بنجرّب الكانفس.
    final startedAt = DateTime.now();
    var reader = native != null ? 'video' : 'js';
    var busy = false;
    var frames = 0, reads = 0, notReady = 0;
    // كل إطار بيجرّب حتة واحدة من الصورة (نص/فوق/وسط/تحت/مدوّر/معكوس): الإطار يفضل رخيص،
    // والدورة كلها بتخلص في أقل من ثانية ونص.
    var attempt = 0;
    var region = '';
    var frameSize = '';
    var throwsInARow = 0, emptyInARow = 0;
    String? lastError;
    var found = false;
    var publishedAt = DateTime.fromMillisecondsSinceEpoch(0);
    String? publishedError;
    _poll = Timer.periodic(const Duration(milliseconds: 250), (t) async {
      if (busy) return;
      busy = true;
      try {
        // إطار لسه مش جاهز (الكاميرا بتفتح أو اتقفلت): مش خطأ، بنستنى اللي بعده
        if (video.readyState < 2 || video.videoWidth <= 0) {
          notReady++;
          return;
        }
        frames++;
        // ثانيتين من غير قراءة والـ native لسه مجابش حاجة: ZXing بتاخد الدور
        if (!found && jsOk && reader != 'js' && DateTime.now().difference(startedAt) >= const Duration(seconds: 2)) {
          reader = 'js';
          throwsInARow = 0;
          emptyInARow = 0;
        }
        final box = cameraCaptureBox(video.videoWidth, video.videoHeight);
        String? code;
        if (reader == 'js') {
          canvas.width = box[4];
          canvas.height = box[5];
          ctx!.drawImage(video, box[0], box[1], box[2], box[3], 0, 0, box[4], box[5]);
          final frame = ctx.getImageData(0, 0, box[4], box[5]);
          frameSize = '${box[4]}×${box[5]}';
          region = const ['نص', 'فوق', 'وسط', 'تحت', 'مدوّر', 'معكوس'][attempt % 6];
          final hit = _JsScan.decode(frame, attempt);
          attempt++;
          reads++;
          throwsInARow = 0;
          if (hit != null && !hit.isUndefinedOrNull) {
            final where = (hit as JSObject).getProperty('region'.toJS);
            if (where.isDefinedAndNotNull) region = (where as JSString).toDart;
            final text = hit.getProperty('text'.toJS);
            if (text.isDefinedAndNotNull) code = (text as JSString).toDart.trim();
          }
        } else {
          JSAny source = video;
          if (reader == 'canvas') {
            canvas.width = box[4];
            canvas.height = box[5];
            ctx!.drawImage(video, box[0], box[1], box[2], box[3], 0, 0, box[4], box[5]);
            source = canvas;
          }
          final hits = await native!.detect(source).toDart;
          reads++;
          throwsInARow = 0;
          if (hits.length > 0) code = hits.toDart.first.rawValue.trim();
        }
        if (code != null && code.isNotEmpty) {
          found = true;
          t.cancel();
          onCode(code);
        } else if (reader != 'js' && ++emptyInARow >= 20 && reader == 'video') {
          // مقروش ٢٠ إطار من غير نتيجة: الكانفس بيجرّب
          reader = 'canvas';
          emptyInARow = 0;
        }
      } catch (e) {
        // أي إطار بيرمي كان بيتبلع في صمت، فالمشكلة كانت مستخبية. الاسم بيتسجل وبيظهر في الشريط.
        lastError = _errorName(e);
        emptyInARow = 0;
        if (reader == 'js') {
          // ZXing نفسها بتفشل: نرجع للـ native لو موجود
          if (++throwsInARow >= 5) {
            reader = native != null ? 'video' : 'js';
            throwsInARow = 0;
          }
        } else if (reader == 'video') {
          if (++throwsInARow >= 5) {
            reader = 'canvas';
            throwsInARow = 0;
          }
        } else {
          reader = 'video'; // الكانفس هو اللي بيرمي: نرجع للفيديو
        }
      } finally {
        busy = false;
        final now = DateTime.now();
        final urgent = found || lastError != publishedError;
        if (urgent || now.difference(publishedAt) >= const Duration(milliseconds: 900)) {
          publishedAt = now;
          publishedError = lastError;
          _publish(ScanDiagnostics(
            formats: _acceptedFormats,
            attempts: frames,
            notReady: notReady,
            reads: reads,
            reader: _readerLabel(reader),
            frame: frameSize,
            region: region,
            lastError: lastError,
            found: found,
          ));
        }
      }
    });
    return null;
  }

  /// اسم المسار اللي بيقرا دلوقتي، زي ما بيظهر في شريط التشخيص.
  String _readerLabel(String reader) => switch (reader) {
        'js' => 'ZXing (JS)',
        'canvas' => 'BarcodeDetector (canvas)',
        _ => 'BarcodeDetector (فيديو)',
      };

  /// الشريط بيتحدث بس لما يحصل جديد أو كل ثانية تقريبًا، عشان الشاشة ما تترسمش ٤ مرات في الثانية.
  void _publish(ScanDiagnostics d) => scanDiagnostics.value = d;

  @override
  Future<void> stop() async {
    _poll?.cancel();
    _poll = null;
    _stream?.getTracks().toDart.forEach((t) => t.stop());
    _stream = null;
    if (scanDiagnostics.value != null) scanDiagnostics.value = null;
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
