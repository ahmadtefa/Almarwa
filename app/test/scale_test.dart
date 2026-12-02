import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/scale_settings.dart';
import 'package:almarwa_lite/screens/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

Future<http.Response> _server(http.Request r) async {
  final p = r.url.path;
  if (p == '/activities') return _j({'activities': [{'id': 1, 'name': 'المحل'}], 'current': 1, 'multiple': false});
  if (p == '/license') return _j({'mode': 'licensed'});
  if (p == '/profile/photo' || p == '/settings/logo') return _j({'data': null});
  if (p == '/settings') return _j({'shopName': 'المروه لايت', 'scalePrefix': '2', 'scaleCodeLen': '6', 'scaleWeightLen': '5', 'scaleDecimals': '3'});
  if (p == '/alerts') return _j({'count': 0});
  if (p == '/items/barcode/2000123012507') {
    return _j({'id': 7, 'name': 'جبنة رومي', 'barcode': null, 'pricePiasters': 30000, 'costPiasters': 0, 'unitType': 'WEIGHT', 'stock': 20000, 'minStock': 0, 'active': true, 'units': [], 'scaleWeightGrams': 1250});
  }
  if (p == '/items/barcode/2999999012507') {
    return _j({'what': 'كود الميزان 999999 مش متسجل لأي صنف.', 'fix': 'افتح الصنف الموزون في شاشة الأصناف واكتب الكود ده في خانة «كود الميزان».', 'message': 'كود الميزان 999999 مش متسجل لأي صنف. افتح الصنف الموزون في شاشة الأصناف واكتب الكود ده في خانة «كود الميزان».'}, 409);
  }
  if (p == '/items/scale/test') {
    return _j(r.url.queryParameters['code'] == '2000123012507'
        ? {'ok': true, 'scaleCode': '000123', 'weightGrams': 1250, 'item': {'id': 7, 'name': 'جبنة رومي'}}
        : {'ok': false, 'why': 'الرقم ده مش على شكل ملصق الميزان.'});
  }
  return _j([]);
}

Future<void> _app(WidgetTester t, Widget home) async {
  final old = FlutterError.onError;
  FlutterError.onError = (d) { if (!'${d.exception}'.contains('overflowed')) old?.call(d); };
  addTearDown(() => FlutterError.onError = old);
  t.view.physicalSize = const Size(1280, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates, home: Scaffold(body: SingleChildScrollView(child: home))));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('the till reads the weight off a scale label: no weight question, price x weight', (t) async {
    SharedPreferences.setMockInitialValues({});
    final api = Api('http://x', client: MockClient(_server))..token = 't'..role = 'OWNER';
    final old = FlutterError.onError;
    FlutterError.onError = (d) { if (!'${d.exception}'.contains('overflowed')) old?.call(d); };
    addTearDown(() => FlutterError.onError = old);
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates, home: Shell(api: api, onLogout: () {})));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('scan')), '2000123012507');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing, reason: 'the label carries the weight, so nothing is asked');
    expect(find.textContaining('جبنة رومي'), findsWidgets);
    expect(find.textContaining('375.00'), findsWidgets, reason: '1.250 kg x 300.00');
  });

  testWidgets('a label whose code no item has says so and how to fix it, and nothing is added', (t) async {
    SharedPreferences.setMockInitialValues({});
    final api = Api('http://x', client: MockClient(_server))..token = 't'..role = 'OWNER';
    final old = FlutterError.onError;
    FlutterError.onError = (d) { if (!'${d.exception}'.contains('overflowed')) old?.call(d); };
    addTearDown(() => FlutterError.onError = old);
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates, home: Shell(api: api, onLogout: () {})));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('scan')), '2999999012507');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('quickSave')), findsNothing, reason: 'it is a scale label, not a barcode to register');
    expect(find.textContaining('كود الميزان'), findsWidgets);
  });

  testWidgets('settings: the test field shows the item and weight, and a bad label says why', (t) async {
    SharedPreferences.setMockInitialValues({});
    final api = Api('http://x', client: MockClient(_server))..token = 't'..role = 'OWNER';
    await _app(t, ScaleSettings(api: api));
    expect(find.byKey(const Key('scaleCodeLen')), findsOneWidget);
    await t.enterText(find.byKey(const Key('scaleProbe')), '2000123012507');
    await t.tap(find.byKey(const Key('scaleTry')));
    await t.pumpAndSettle();
    expect(find.textContaining('جبنة رومي'), findsOneWidget);
    expect(find.textContaining('1.25 كجم'), findsOneWidget);
    await t.enterText(find.byKey(const Key('scaleProbe')), '123');
    await t.tap(find.byKey(const Key('scaleTry')));
    await t.pumpAndSettle();
    expect(find.textContaining('مش على شكل ملصق'), findsOneWidget);
  });
}
