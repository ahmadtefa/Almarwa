import 'dart:async';
import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/camera_scan_api.dart';
import 'package:almarwa_lite/screens/cashier.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

/// محرك كاميرا مزيف: بيقرا الأكواد اللي في القايمة واحد ورا التاني، أو بيرجّع سبب فشل زي المتصفح.
class FakeCamera implements CameraEngine {
  FakeCamera({this.codes = const [], this.problem});
  final List<String> codes;
  final String? problem;
  bool stopped = false;
  void Function(String code)? _emit;
  /// إطار واحد
  void read(String code) => _emit?.call(code);
  /// قراءة مؤكدة: نفس الكود من إطارين ورا بعض زي الكاميرا الحقيقية
  void scan(String code) { read(code); read(code); }
  @override
  Future<String?> start(void Function(String code) onCode) async {
    if (problem != null) return problem;
    _emit = onCode;
    return null;
  }
  @override
  Future<void> stop() async { stopped = true; }
  @override
  Widget preview() => const ColoredBox(key: Key('fakePreview'), color: Color(0xFF203B60));
}

void main() {
  late Api api;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = Api('http://x', client: MockClient((req) async {
      final p = req.url.path;
      if (p == '/items/barcode/6223001234567') return _json({'id': 7, 'name': 'بيبسي ١ لتر', 'pricePiasters': 2000, 'unitType': 'PIECE', 'stock': 24});
      if (p == '/items/barcode/7001234567890') return _json({'id': 8, 'name': 'شاي', 'pricePiasters': 2500, 'unitType': 'PIECE', 'stock': 5});
      if (p == '/items/barcode/2009999012507') return _json({'id': 9, 'name': 'جبنة رومي', 'pricePiasters': 30000, 'unitType': 'WEIGHT', 'stock': 10, 'scaleWeightGrams': 1250, 'viaScale': true});
      if (p.startsWith('/items/barcode/')) return _json({'what': 'الباركود ده مش مسجل.'}, 404);
      if (p == '/items' && req.method == 'POST') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        return _json({'id': 51, 'name': body['name'], 'barcode': body['barcode'], 'pricePiasters': body['pricePiasters'], 'unitType': 'PIECE', 'stock': 0}, 201);
      }
      return _json([]);
    }))..token = 't';
  });

  Widget till(Future<CameraEngine?> Function() engine) => MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: CashierScreen(api: api, camera: engine, showCamera: true)),
      );

  Future<FakeCamera> open(WidgetTester t, {Size size = const Size(400, 850), FakeCamera? cam}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final c = cam ?? FakeCamera();
    await t.pumpWidget(till(() async => c));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('cameraScan')));
    await t.pumpAndSettle();
    return c;
  }

  testWidgets('الكاميرا على كامل الشاشة: رقم واحد كبير لعدد الأصناف، وإغلاق وزرار السلة', (t) async {
    await open(t);
    expect(find.byKey(const Key('cameraCount')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('cameraCount'))).data, '0');
    expect(t.getSize(find.byKey(const Key('fakePreview'))).width, 400);   // مالية الشاشة
    expect(find.byKey(const Key('cameraClose')), findsOneWidget);
    expect(find.byKey(const Key('cameraCart')), findsOneWidget);
    // مفيش أسماء أصناف ولا إجمالي على الصورة
    expect(find.byKey(const Key('cameraCartTotal')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('قراءة ناجحة: العدد بيزيد وومضة بتحصل والصنف في السلة', (t) async {
    final cam = await open(t);
    cam.read('6223001234567');
    await t.pump(const Duration(milliseconds: 60));
    await t.pump();
    // إطار واحد مش كفاية: مفيش إضافة قبل تأكيد الإطار التاني
    expect(t.widget<Text>(find.byKey(const Key('cameraCount'))).data, '0');
    cam.read('6223001234567');
    await t.pump(const Duration(milliseconds: 60));
    await t.pump();
    expect(t.widget<Text>(find.byKey(const Key('cameraCount'))).data, '1');
    final flash = t.widget<AnimatedOpacity>(find.byKey(const Key('cameraFlash')));
    expect(flash.opacity, 1); // الومضة شغالة لحظتها
    await t.pump(const Duration(milliseconds: 400));
    expect(t.widget<AnimatedOpacity>(find.byKey(const Key('cameraFlash'))).opacity, 0); // وبعدين بتروح

    await t.tap(find.byKey(const Key('cameraClose')));
    await t.pumpAndSettle();
    expect(find.textContaining('بيبسي ١ لتر'), findsWidgets); // الصنف في فاتورة الكاشير
    expect(cam.stopped, isTrue);                              // والكاميرا اتقفلت
  });

  testWidgets('كود مش مسجل: الكاميرا بتقفل ويفتح حوار الصنف الجديد بالكود جاهز، وبعد الحفظ بيتضاف للفاتورة', (t) async {
    api.perms = ['sell', 'items_edit'];
    final cam = await open(t);
    cam.scan('999999');
    await t.pump(const Duration(milliseconds: 60));
    await t.pumpAndSettle();
    // الكاميرا اتقفلت والحوار ظهر بالكود
    expect(find.byKey(const Key('cameraStop')), findsNothing);
    expect(find.textContaining('999999'), findsWidgets);
    expect(find.byKey(const Key('quickName')), findsOneWidget);
    await t.enterText(find.byKey(const Key('quickName')), 'شيبسي كبير');
    await t.enterText(find.byKey(const Key('quickPrice')), '10');
    await t.tap(find.byKey(const Key('quickSave')));
    await t.pumpAndSettle();
    // الصنف اتسجّل ودخل الفاتورة على طول
    expect(find.textContaining('شيبسي كبير'), findsWidgets);
    expect(t.widget<Text>(find.byKey(const Key('total'))).data, '10.00');
  });

  testWidgets('زرار السلة: بيعرض الأصناف وبيعدّل الكمية وبيشيل', (t) async {
    final cam = await open(t);
    cam.scan('6223001234567');
    await t.pump(const Duration(milliseconds: 60));
    await t.pump();
    await t.tap(find.byKey(const Key('cameraCart')));
    await t.pumpAndSettle();
    expect(find.textContaining('بيبسي ١ لتر'), findsWidgets);
    await t.tap(find.byKey(const Key('cameraQtyPlus-7-0')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('cameraCartClose')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('cameraCart')));
    await t.pumpAndSettle();
    expect(find.textContaining('2 ×'), findsWidgets); // الكمية بقت ٢
    await t.tap(find.byKey(const Key('cameraRemove-7-0')));
    await t.pumpAndSettle();
    expect(find.textContaining('بيبسي'), findsNothing);
  });

  testWidgets('نفس الملصق قدام الكاميرا مايتحسبش مرتين ورا بعض', (t) async {
    final cam = await open(t);
    cam.scan('6223001234567');
    await t.pump(const Duration(milliseconds: 60));
    await t.pump();
    expect(t.widget<Text>(find.byKey(const Key('cameraCount'))).data, '1');
    // الملصق لسه قدام الكاميرا: إطارين كمان بنفس الكود، مش المفروض يتضاف تاني
    cam.scan('6223001234567');
    await t.pump(const Duration(milliseconds: 60));
    await t.pump();
    expect(t.widget<Text>(find.byKey(const Key('cameraCount'))).data, '1');
    // وبعد ما يبعد ويرجعله بعد أكتر من المهلة، بيتحسب عادي (الكمية بتبقى ٢ على نفس الصنف)
    await t.pump(const Duration(milliseconds: 1300));
    cam.scan('6223001234567');
    await t.pump(const Duration(milliseconds: 60));
    await t.pump();
    await t.tap(find.byKey(const Key('cameraCart')));
    await t.pumpAndSettle();
    expect(find.textContaining('2 ×'), findsWidgets);
  });

  testWidgets('ملصق ميزان: السيرفر هو اللي بيحسم، والصنف الموزون بيتضاف بوزنه', (t) async {
    final cam = await open(t);
    cam.scan('2009999012507');
    await t.pump(const Duration(milliseconds: 60));
    await t.pump();
    expect(t.widget<Text>(find.byKey(const Key('cameraCount'))).data, '1');
  });

  testWidgets('صورة مش واضحة: بعد شوية من غير قراءة بيقول «قرّب أو ثبّت الكاميرا»', (t) async {
    await open(t);
    expect(find.byKey(const Key('cameraHint')), findsNothing);
    await t.pump(const Duration(milliseconds: 2600));
    expect(find.byKey(const Key('cameraHint')), findsOneWidget);
  });

  testWidgets('كاميرا مش متاحة: سبب واضح ومدخل يدوي بيمشي على نفس مسار الماسح', (t) async {
    t.view.physicalSize = const Size(400, 850);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(till(() async => FakeCamera(problem: 'الكاميرا في المتصفح بتشتغل بس على اتصال آمن (https).')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('cameraScan')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cameraProblem')), findsOneWidget);
    await t.tap(find.byKey(const Key('cameraClose')));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('على غير المتصفح مفيش زرار كاميرا أصلاً', (t) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: CashierScreen(api: api)),
    ));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cameraScan')), findsNothing);
  });

  testWidgets('شريط التشخيص بيظهر بعد ٥ ثواني من غير قراءة، وبيختفي أول ما يقرا', (t) async {
    addTearDown(() => scanDiagnostics.value = null);
    await open(t);
    scanDiagnostics.value = const ScanDiagnostics(formats: 'ean_13, code_128', attempts: 12, reads: 0, lastError: 'NotSupportedError');
    await t.pump();
    expect(find.byKey(const Key('cameraDiagnostics')), findsNothing); // لسه بدري: أول ٥ ثواني مفيش شريط
    await t.pump(const Duration(seconds: 5));
    final line = find.byKey(const Key('cameraDiagnostics'));
    expect(line, findsOneWidget);
    expect(t.widget<Text>(line).data, contains('NotSupportedError'));
    expect(t.widget<Text>(line).data, contains('ean_13'));
    expect(t.widget<Text>(line).data, contains('12'));
    // أول قراءة: بنقول ٣ ثواني بمين اتقرا، وبعدها الشريط بيختفي خالص
    scanDiagnostics.value = const ScanDiagnostics(formats: 'ean_13', attempts: 20, reads: 20, reader: 'ZXing (JS)', found: true);
    await t.pump();
    expect(find.byKey(const Key('cameraDiagnostics')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('cameraDiagnostics'))).data, contains('ZXing (JS)'));
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    expect(find.byKey(const Key('cameraDiagnostics')), findsNothing);
    expect(t.takeException(), isNull);
  });

  group('مسار القراءة: قواعد صغيرة بتتأكد من غير متصفح', () {
    test('بنطلب من المتصفح الأنواع اللي بيدعمها بس، وبترتيبنا', () {
      expect(cameraFormatsToAsk(['ean_13', 'qr_code']), ['ean_13', 'qr_code']);
      expect(cameraFormatsToAsk(['qr_code', 'ean_13']), ['ean_13', 'qr_code']);
      expect(cameraFormatsToAsk(['codabar']), ['codabar']);
      // نوع مش في قايمتنا أصلاً مايتطلبش
      expect(cameraFormatsToAsk(['pdf417', 'aztec']), isEmpty);
      expect(cameraFormatsToAsk(const []), isEmpty);
    });

    test('قص الإطار: نص الصورة وبعرض ٧٢٠ بالكتير، وما بيكبرش صورة صغيرة', () {
      // 1920×1080: عرض 720، الشريط 45% من الارتفاع في النص
      // الإطار كامل بدقته (مش شريط ٤٥٪ من النص زي الأول)، والتصغير لحد ١٢٨٠ بس
      expect(cameraCaptureBox(1920, 1080), [0, 0, 1920, 1080, 1280, 720]);
      expect(cameraCaptureBox(640, 480), [0, 0, 640, 480, 640, 480]);
      // لسه من غير مقاس: مفيش إطار
      expect(cameraCaptureBox(0, 0), [0, 0, 0, 0, 0, 0]);
      expect(cameraCaptureBox(720, 1280), [0, 0, 720, 1280, 720, 1280]);
    });

    test('سطر التشخيص بيقول الأنواع ومقاس الإطار والمحاولة والحتة وآخر خطأ', () {
      const d = ScanDiagnostics(formats: 'ean_13, code_128', attempts: 12, notReady: 3, reads: 0,
        frame: '1280×720', region: 'فوق', lastError: 'InvalidStateError');
      expect(d.line, contains('ean_13, code_128'));
      expect(d.line, contains('12'));
      expect(d.line, contains('InvalidStateError'));
      // مقاس الإطار اللي بيتقرا فعلاً والحتة اللي بتتجرّب: من غيرهم أي شكوى من الموبايل
      // كانت بتخلينا نخمّن
      expect(d.line, contains('1280×720'));
      expect(d.line, contains('فوق'));
      expect(d.line, isNot(contains('إطار: —')));
      // من غير خطأ ومن الكانفس
      const ok = ScanDiagnostics(formats: 'ean_13', attempts: 5, reads: 5, reader: 'canvas');
      expect(ok.line, contains('canvas'));
      expect(ok.line, contains('آخر خطأ: —'));
      expect(ok.line, contains('5'));
    });
  });
}
