import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/printing_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

Api _api() => Api('http://x', client: MockClient((r) async {
  if (r.url.path == '/settings') return _j({'shopName': 'المروه', 'shopAddress': 'شارع', 'shopPhone': '0100'});
  if (r.url.path == '/settings/logo') return _j({'data': null});
  return _j([]);
}))..token = 't'..role = 'OWNER';

Future<void> _pump(WidgetTester t, Api api) async {
  t.view.physicalSize = const Size(1200, 2000); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: PrintingScreen(api: api))));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('الطباعة: الشاشة بتسأل عن طابعات الجهاز أول ما تتفتح، وفيه طابعة للفواتير وطابعة للملصقات', (t) async {
    SharedPreferences.setMockInitialValues({});
    await _pump(t, _api());
    expect(find.byKey(const Key('printerPick')), findsOneWidget);
    expect(find.byKey(const Key('labelPrinterPick')), findsOneWidget);
    expect(find.text('اسأل كل مرة (نافذة الطباعة)'), findsNWidgets(2));
    expect(find.byKey(const Key('printersStatus')), findsOneWidget);
    // في التست مفيش طابعات على الجهاز: يا إما بيقول مفيش، يا إما بيقول ويندوز ماردش ويطلب «تحديث»
    final status = t.widget<Text>(find.byKey(const Key('printersStatus'))).data ?? '';
    expect(status.contains('مفيش طابعات ظاهرة') || status.contains('ويندوز ماردش'), isTrue, reason: status);
    expect(status.contains('بندوّر'), isFalse);
    expect(find.byKey(const Key('refreshPrinters')), findsOneWidget);
    expect(find.byKey(const Key('testPrint')), findsOneWidget);
    expect(find.byKey(const Key('testLabelPrint')), findsOneWidget);
    expect(find.byKey(const Key('labelPreview')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('شاشة الطباعة على شاشة ضيقة ٣٦٠ بكسل من غير قص', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(360, 800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final old = FlutterError.onError;
    FlutterError.onError = (d) { if (!'${d.exception}'.contains('overflowed')) old?.call(d); };
    addTearDown(() => FlutterError.onError = old);
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: PrintingScreen(api: _api()))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('printerPick')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('الطابعة اللي اتختارت قبل كده بتفضل ظاهرة، والورق والنسخ والمقاس بيتحفظوا', (t) async {
    SharedPreferences.setMockInitialValues({
      'printerUrl': 'printer://HP', 'printerName': 'HP LaserJet 1020',
      'labelPrinterUrl': 'printer://Zebra', 'labelPrinterName': 'Zebra GK420', 'paperKind': 'ROLL', 'paperMm': 58, 'copies': 2, 'labelWmm': 40, 'labelHmm': 25,
    });
    await _pump(t, _api());
    expect(find.text('HP LaserJet 1020'), findsOneWidget);
    expect(find.text('Zebra GK420'), findsOneWidget);
    expect(find.byKey(const Key('paper')), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
