import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/items.dart';
import 'package:almarwa_lite/screens/table.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// «قيمة المخزون» = التكلفة × الرصيد، للمالك بس، ومجموع العمود لازم يساوي إجمالي تقرير قيمة المخزون.
http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  // زيت 24 × 45.00 = 1080.00 · سكر 40 × 26.00 = 1040.00 · أرز بالوزن 5000 جم × 39.00/كجم = 195.00
  final items = [
    {'id': 7, 'name': 'زيت', 'pricePiasters': 6000, 'costPiasters': 4500, 'stock': 24, 'unitType': 'PIECE', 'units': []},
    {'id': 8, 'name': 'سكر', 'pricePiasters': 3500, 'costPiasters': 2600, 'stock': 40, 'unitType': 'PIECE', 'units': []},
    {'id': 9, 'name': 'أرز', 'pricePiasters': 7800, 'costPiasters': 3900, 'stock': 5000, 'unitType': 'WEIGHT', 'units': []},
  ];
  const reportTotal = 108000 + 104000 + 19500; // 2,315.00 بالقرش

  Future<void> open(WidgetTester t, {required List<String> perms, required String role}) async {
    SharedPreferences.setMockInitialValues({});
    final api = Api('http://x', client: MockClient((r) async {
      if (r.url.path == '/categories') return _j([]);
      if (r.url.path == '/items') return _j(items);
      if (r.url.path == '/reports/stock-value') return _j({'stockValueAtCostPiasters': reportTotal});
      return _j([]);
    }))..token = 't'..role = role..perms = perms;
    t.view.physicalSize = const Size(1366, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('ar')], home: Scaffold(body: ItemsScreen(api: api))));
    await t.pumpAndSettle();
  }

  testWidgets('عمود قيمة المخزون ظاهر للمالك، وكل سطر بمعادلته', (t) async {
    await open(t, perms: const ['items_edit', 'cost', 'stock_manage'], role: 'OWNER');
    expect(find.text('قيمة المخزون'), findsOneWidget);
    expect(t.widget<MoneyCell>(find.byKey(const Key('stockValue-7'))).text, '1,080.00');
    expect(t.widget<MoneyCell>(find.byKey(const Key('stockValue-8'))).text, '1,040.00');
    // الوزن: ٥ كجم × ٣٩٫٠٠ = ١٩٥٫٠٠ (الرصيد متسجل بالجرام)
    expect(t.widget<MoneyCell>(find.byKey(const Key('stockValue-9'))).text, '195.00');
  });

  testWidgets('مجموع العمود = إجمالي قيمة المخزون في التقارير', (t) async {
    await open(t, perms: const ['items_edit', 'cost', 'stock_manage'], role: 'OWNER');
    final sum = items.fold<int>(0, (a, i) => a + stockValueOf(i));
    expect(sum, reportTotal);
    final shown = [7, 8, 9].map((id) => t.widget<MoneyCell>(find.byKey(Key('stockValue-$id'))).text).toList();
    final shownPiasters = shown.map((s) => (double.parse(s.replaceAll(',', '')) * 100).round()).fold<int>(0, (a, v) => a + v);
    expect(shownPiasters, reportTotal);
  });

  testWidgets('الكاشير مش شايف عمود قيمة المخزون ولا التكلفة', (t) async {
    await open(t, perms: const ['sell', 'return'], role: 'CASHIER');
    expect(find.text('قيمة المخزون'), findsNothing);
    expect(find.text('سعر التكلفة'), findsNothing);
    expect(find.byKey(const Key('stockValue-7')), findsNothing);
  });
}
