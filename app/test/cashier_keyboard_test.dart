// الكيبورد على الموبايل: الخانة ما تمسكش الفوكس لوحدها، وما ترجعوش بعد كل صنف،
// ولمسة برّه الخانة أو فتح الكاميرا بيقفلوه. على الديسكتوب الماسح بيكتب في الخانة،
// فالفوكس بيفضل عليها (ده اللي بيتأكد في التست الأخير).
import 'dart:convert';

import 'package:almarwa_lite/api.dart';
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

void main() {
  late Api api;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = Api('http://x', client: MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _json({'shopName': 'المحل'});
      if (p == '/items/barcode/111') return _json({'id': 1, 'name': 'شاي', 'pricePiasters': 2500, 'unitType': 'PIECE', 'stock': 99});
      if (p.startsWith('/items/barcode/')) return _json({'message': 'مش مسجل'}, 404);
      if (p == '/sales') return _json({'number': 1, 'totalPiasters': 2500, 'cashPiasters': 2500, 'cardPiasters': 0, 'changePiasters': 0, 'discountPiasters': 0, 'subtotalPiasters': 2500}, 201);
      return _json([]);
    }))..token = 't';
  });

  Future<void> open(WidgetTester t, {required Size size}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: CashierScreen(api: api, showCamera: true)),
    ));
    await t.pumpAndSettle();
  }

  bool scanFocused(WidgetTester t) {
    final f = find.byKey(const Key('scan'));
    if (f.evaluate().isEmpty) return false;
    return t.widget<TextField>(f).focusNode?.hasFocus ?? false;
  }

  Future<void> scan(WidgetTester t, String code) async {
    await t.enterText(find.byKey(const Key('scan')), code);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
  }

  testWidgets('موبايل: الخانة ما بتمسكش الفوكس لما الشاشة تفتح (الكيبورد مقفول)', (t) async {
    await open(t, size: const Size(412, 892));
    expect(find.byKey(const Key('phoneSell')), findsOneWidget);
    expect(scanFocused(t), isFalse);
  });

  testWidgets('موبايل: بعد مسح صنف الفوكس ما بيرجعش لوحده', (t) async {
    await open(t, size: const Size(412, 892));
    await t.tap(find.byKey(const Key('scan'))); // الكاشير لمس الخانة بنفسه
    await t.pumpAndSettle();
    expect(scanFocused(t), isTrue);
    await scan(t, '111');
    expect(find.text('شاي'), findsWidgets);
    expect(scanFocused(t), isFalse, reason: 'الكيبورد ما يرجعش لوحده بعد الصنف');
  });

  testWidgets('موبايل: لمسة برّه الخانة بتقفل الكيبورد', (t) async {
    await open(t, size: const Size(412, 892));
    await t.tap(find.byKey(const Key('scan')));
    await t.pumpAndSettle();
    expect(scanFocused(t), isTrue);
    // Touch the empty invoice, not an absolute point that moved into the scan field.
    final emptyInvoice = find.text('الفاتورة فاضية');
    expect(emptyInvoice.hitTestable(), findsOneWidget);
    await t.tap(emptyInvoice);
    await t.pumpAndSettle();
    expect(scanFocused(t), isFalse);
  });

  testWidgets('موبايل: فتح الكاميرا بيقفل الكيبورد', (t) async {
    await open(t, size: const Size(412, 892));
    await t.tap(find.byKey(const Key('scan')));
    await t.pumpAndSettle();
    expect(scanFocused(t), isTrue);
    await t.tap(find.byKey(const Key('cameraScan')));
    await t.pumpAndSettle();
    // الكاميرا مش متاحة في التست، فبيظهر البديل اليدوي — المهم إن خانة المسح سابت الفوكس
    expect(find.byKey(const Key('cameraWhy')), findsOneWidget);
    final stillOnScan = find.byKey(const Key('scan')).evaluate().isEmpty ? false : scanFocused(t);
    expect(stillOnScan, isFalse);
  });

  testWidgets('ديسكتوب: الخانة ماسكة الفوكس للماسح، وبترجع بعد كل صنف', (t) async {
    await open(t, size: const Size(1280, 800));
    expect(scanFocused(t), isTrue);
    await scan(t, '111');
    expect(scanFocused(t), isTrue);
  });
}
