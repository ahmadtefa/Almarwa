// بنود القبول السبعة اللي في ملاحظات المراجعة (v1.2) اللي بتتجرّب على الشاشة:
// ٢ المسح بالكاميرا (كاميرا مش متاحة)، ٣ التابين بالأرقام اللي في الملف (170.00 و60.00)،
// ٤ مساحة الضغط (المركز/الأركان/الفراغ بين زرارين)، ٥ طابور الأوفلاين (٥ فواتير = 600.75)،
// ٧ كارت الكاشير مش بيتحط صنف. البنود اللي بتتحقق على السيرفر في backend/test/acceptance-checklist.spec.ts.
import 'dart:convert';

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/camera_scan_api.dart';
import 'package:almarwa_lite/screens/cashier.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

Future<void> _scan(WidgetTester t, String code) async {
  await t.enterText(find.byKey(const Key('scan')), code);
  await t.testTextInput.receiveAction(TextInputAction.done);
  await t.pumpAndSettle();
}

String? _total(WidgetTester t) => t.widget<Text>(find.byKey(const Key('total'))).data;

void main() {
  var online = true;
  final postedKeys = <String>[];
  final postedTotals = <int>[];
  late Api api;

  // الأصناف اللي في الملف: 25.00 و120.00 و15.00 للتابين، والخمسة مبالغ الأوفلاين
  const prices = {
    '6221001': 2500, '6221002': 2500, '62210010': 3000,
    'B120': 12000, 'B15': 1500,
    'O120': 12000, 'O7550': 7550, 'O300': 30000, 'O4525': 4525, 'O60': 6000,
  };
  var nextNumber = 0;

  setUp(() {
    online = true;
    postedKeys.clear();
    postedTotals.clear();
    nextNumber = 0;
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _json({'shopName': 'المحل', 'receiptFooter': 'شكرا'});
      if (p.startsWith('/auth/badge-check')) {
        final code = req.url.queryParameters['code'] ?? '';
        if (code == 'CARD-TEST') return _json({'isBadge': true, 'name': 'كاشير اختبار'});
        return _json({'isBadge': false});
      }
      if (p.startsWith('/items/barcode/')) {
        final code = Uri.decodeComponent(p.split('/').last);
        final price = prices[code];
        if (price == null) return _json({'message': 'الباركود ده مش مسجل.', 'code': 'NOT_FOUND'}, 404);
        return _json({'id': code.hashCode & 0xffff, 'name': 'صنف $code', 'pricePiasters': price, 'unitType': 'PIECE', 'stock': 99});
      }
      if (p == '/sales' && req.method == 'POST') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        if (!online) throw http.ClientException('no connection');
        // الفاتورة في الباتش ملهاش إجمالي جاهز: بيتحسب من سطورها زي ما السيرفر بيعمل
        final lines = (body['lines'] as List? ?? const []).cast<Map>();
        final gross = lines.fold<int>(0, (x, l) => x + ((l['unitPricePiasters'] as num).toInt() * (l['qty'] as num).toInt()));
        final total = gross - (((body['discountPiasters'] as num?) ?? 0).toInt());
        postedKeys.add('${body['clientKey']}');
        postedTotals.add(total);
        nextNumber++;
        return _json({'number': nextNumber, 'totalPiasters': total, 'subtotalPiasters': total,
          'discountPiasters': 0, 'cashPiasters': body['cashPiasters'], 'cardPiasters': body['cardPiasters'],
          'changePiasters': 0}, 201);
      }
      return _json([]);
    });
    api = Api('http://x', client: client)..token = 't';
  });

  Widget app({CameraEngine? Function()? camera}) => MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        // زرار الكاميرا في الويب بس، فبنطلب ظهوره صريح هنا عشان نجرّب سلوكه
        home: Scaffold(body: CashierScreen(api: api, camera: camera == null ? null : () async => camera(), showCamera: true)),
      );

  Future<void> open(WidgetTester t, {Size size = const Size(1280, 800), CameraEngine? Function()? camera}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(app(camera: camera));
    await t.pumpAndSettle();
  }

  Future<void> pay(WidgetTester t) async {
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    if (find.text('تمام').evaluate().isNotEmpty) {
      await t.tap(find.text('تمام'));
      await t.pumpAndSettle();
    }
  }

  // ── ٣) تابين لفاتورتين من غير خلط البنود ─────────────────────────────────
  testWidgets('٣) تابين: 170.00 و60.00، ومفيش سطر بيعدّي من تاب لتاب', (t) async {
    await open(t);
    await _scan(t, '6221001'); // 25.00
    await _scan(t, '6221001');
    await _scan(t, 'B120');    // 120.00
    expect(_total(t), '170.00');

    await t.sendKeyEvent(LogicalKeyboardKey.f9); // تاب تاني
    await t.pumpAndSettle();
    expect(_total(t), '0.00');
    for (var i = 0; i < 4; i++) {
      await _scan(t, 'B15'); // 15.00 × 4
    }
    expect(_total(t), '60.00');

    // نرجع ونروح تلات مرات: كل تاب بيحتفظ بسطوره وإجماليه
    for (var i = 0; i < 3; i++) {
      await t.tap(find.byKey(const Key('tab0')));
      await t.pumpAndSettle();
      expect(_total(t), '170.00');
      await t.tap(find.byKey(const Key('tab1')));
      await t.pumpAndSettle();
      expect(_total(t), '60.00');
    }
    // ومجموع الاتنين 230.00 مش في فاتورة واحدة
    expect(find.text('230.00'), findsNothing);
  });

  testWidgets('٣ب) قفل تاب فيه بنود بيسأل، وبعدها التاني لسه زي ما هو', (t) async {
    await open(t);
    await _scan(t, '6221001');
    await t.sendKeyEvent(LogicalKeyboardKey.f9);
    await t.pumpAndSettle();
    await _scan(t, 'B15');
    await t.tap(find.byKey(const Key('tabClose')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('closeTabConfirm')), findsOneWidget); // بيسأل قبل ما يرمي البنود
    await t.tap(find.byKey(const Key('closeTabConfirm')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('tab1')), findsNothing); // التاني اتقفل
    expect(_total(t), '25.00');                          // والأول لسه بسطره
  });

  // ── ٤) مساحة الضغط: المركز والأركان جوّه الحد، والفراغ بين زرارين ما بيسجّلش ──
  testWidgets('٤) زرار «شاشة العرض» بيسجّل من المركز ومن الأركان جوّه الحد', (t) async {
    await open(t);
    final r = t.getRect(find.byKey(const Key('tvBtn')));
    final points = <Offset>[
      r.center,
      Offset(r.left + 2, r.top + 2),
      Offset(r.right - 2, r.top + 2),
      Offset(r.left + 2, r.bottom - 2),
      Offset(r.right - 2, r.bottom - 2),
    ];
    for (final p in points) {
      await t.tapAt(p);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('tvEnable')), findsOneWidget, reason: 'الضغطة عند $p لازم تفتح شاشة العرض');
      await t.tapAt(const Offset(5, 5)); // نقفل الحوار من برّه
      await t.pumpAndSettle();
    }
  });

  testWidgets('٤ب) الضغط في نص الفراغ بين زرارين ما بيشغّلش واحد منهم', (t) async {
    await open(t);
    // «إضافة الصنف» و«كاميرا الموبايل» جنب بعض في سطر الإضافة، وبينهم فراغ حقيقي
    final a = t.getRect(find.byKey(const Key('addItemBtn')));
    final b = t.getRect(find.byKey(const Key('cameraScan')));
    final left = a.left <= b.left ? a : b;
    final right = a.left <= b.left ? b : a;
    expect(right.left - left.right, greaterThan(2), reason: 'لازم يكون فيه فراغ فعلي بين الزرارين');
    await t.tapAt(Offset((left.right + right.left) / 2, left.center.dy));
    await t.pumpAndSettle();
    // مفيش حوار إضافة صنف ولا شاشة كاميرا: الضغطة في الفراغ ما سجلتش زرار
    expect(find.byKey(const Key('quickName')), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('٤ج) أزرار الشريط الجانبي متراكبة من غير فراغ بينها (ملاحظة مقاس)', (t) async {
    await open(t);
    final r1 = t.getRect(find.byKey(const Key('returnBtn')));
    final r2 = t.getRect(find.byKey(const Key('reprintLast')));
    final r3 = t.getRect(find.byKey(const Key('tvBtn')));
    // مسجّلين هنا كملاحظة على التصميم: 52 بكسل للزرار، وصفر فراغ بينهم
    expect([r1.height, r2.height, r3.height], [52.0, 52.0, 52.0]);
    expect(r2.top - r1.bottom, 0);
    expect(r3.top - r2.bottom, 0);
  });

  // ── ٥) طابور الأوفلاين: ٥ فواتير = 600.75، والمؤشر بيقول العدد الحقيقي ────
  testWidgets('٥) ٥ فواتير والنت مقطوع: المؤشر بيقول ٥ والمجموع 600.75، وبعد الرجوع مفيش معلّق', (t) async {
    online = false;
    await open(t);
    for (final code in ['O120', 'O7550', 'O300', 'O4525', 'O60']) {
      await _scan(t, code);
      await pay(t);
    }
    expect(find.byKey(const Key('offlineBar')), findsOneWidget);
    final count = t.widget<Text>(find.byKey(const Key('pendingCount'))).data!;
    expect(count.contains('5'), isTrue, reason: 'المؤشر لازم يقول عدد ٥: $count');
    expect(t.widget<Text>(find.byKey(const Key('lastSync'))).data, contains('غير متصل'));

    // اللي محفوظ فعلاً على الجهاز: ٥ فواتير بمجموع 600.75
    final prefs = await SharedPreferences.getInstance();
    final saved = (jsonDecode(prefs.getString('pendingSales') ?? '[]') as List).cast<Map>();
    expect(saved.length, 5);
    // الطابور بيحفظ السطور نفسها، فالمجموع بيتحسب منها زي ما الشاشة بتحسبه
    final sum = saved.fold<int>(0, (a, s) {
      final c = s['cart'] as Map;
      final lines = (c['lines'] as List? ?? const []).cast<Map>();
      final gross = lines.fold<int>(0, (x, l) => x + ((l['price'] as num).toInt() * (l['qty'] as num).toInt()));
      return a + gross - ((c['discount'] as num?) ?? 0).toInt();
    });
    expect(sum, 60075);

    // النت رجع: الطابور بيترحّل لوحده، والمؤشر بيختفي، وكل فاتورة بمفتاحها مرة واحدة
    online = true;
    await t.tap(find.byKey(const Key('retryNow')));
    // الترحيل بيكلم السيرفر: بنسيب الإطارات تجري لحد ما الطابور يخلص
    for (var i = 0; i < 30 && find.byKey(const Key('offlineBar')).evaluate().isNotEmpty; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const Key('offlineBar')), findsNothing);
    expect(postedKeys.length, 5);
    expect(postedKeys.toSet().length, 5, reason: 'مفيش مفتاح متكرر');
    expect(postedTotals.fold<int>(0, (a, b) => a + b), 60075);
  });

  // ── ٧) كارت الكاشير مش بيتحط صنف ────────────────────────────────────────
  testWidgets('٧) كارت الكاشير: مفيش سطر في الفاتورة، وبيقول اسم صاحبه', (t) async {
    await open(t);
    await _scan(t, 'CARD-TEST');
    expect(_total(t), '0.00');
    expect(find.textContaining('كاشير اختبار'), findsWidgets);
    expect(find.textContaining('كارت دخول'), findsWidgets);
  });

  // ── ٢) الكاميرا مش متاحة: رسالة واضحة + إدخال يدوي ───────────────────────
  testWidgets('٢) الكاميرا مش متاحة: بيقول ليه، والإدخال اليدوي بيضيف الصنف مرة واحدة', (t) async {
    await open(t, camera: () => null);
    await t.tap(find.byKey(const Key('cameraScan')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cameraWhy')), findsOneWidget);
    await t.enterText(find.byKey(const Key('cameraManual')), '6221001');
    await t.tap(find.byKey(const Key('cameraManualOk')));
    await t.pumpAndSettle();
    expect(_total(t), '25.00');
  });
}
