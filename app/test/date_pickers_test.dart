import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/items.dart';
import 'package:almarwa_lite/screens/stock.dart';

/// كل حقل تاريخ بيتفتح بتقويم، مش كتابة نص حر.
http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  testWidgets('كارت الصنف: «من» و«إلى» بيتفتحوا بتقويم مش بخانة كتابة', (t) async {
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/categories') return _j([]);
      if (p == '/items') return _j([{'id': 7, 'name': 'زيت', 'pricePiasters': 6000, 'costPiasters': 4500, 'stock': 10, 'unitType': 'PIECE', 'units': [], 'barcode': '1'}]);
      if (p.startsWith('/items/7/card')) return _j({'item': {'id': 7, 'name': 'زيت', 'unitType': 'PIECE', 'stock': 10, 'pricePiasters': 6000, 'costPiasters': 4500},
        'from': '2026-12-01', 'to': '2026-12-24',
        'totals': {'soldQty': 0, 'salesPiasters': 0, 'purchasedQty': 0, 'profitPiasters': 0}, 'sales': [], 'salesLines': [], 'moves': []});
      if (p.endsWith('/price-log')) return _j([]);
      return _j([]);
    }))..token = 't'..role = 'OWNER'..perms = const ['items_edit', 'cost', 'stock_manage'];
    t.view.physicalSize = const Size(1366, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates, home: Scaffold(body: ItemsScreen(api: api))));
    await t.pumpAndSettle();
    // من قايمة الأصناف: زرار «كارت الصنف» بيفتح الكارت
    await t.tap(find.byKey(const Key('card-7')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cardFrom')), findsOneWidget);
    expect(t.widget(find.byKey(const Key('cardFrom'))), isNot(isA<TextField>()));
    await t.tap(find.byKey(const Key('cardFrom')));
    await t.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
  });

  testWidgets('استلام بضاعة: تاريخ الصلاحية تقويم مش خانة كتابة', (t) async {
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/items') return _j([{'id': 1, 'name': 'لبن جهينة', 'pricePiasters': 2500, 'unitType': 'PIECE', 'stock': 0, 'hasExpiry': true}]);
      if (p == '/stock/low') return _j([]);
      return _j([]);
    }))..token = 't'..perms = const ['stock_receive', 'cost'];
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates, home: Scaffold(body: StockScreen(api: api))));
    for (var i = 0; i < 12; i++) { await t.pump(const Duration(milliseconds: 100)); }
    await t.tap(find.byKey(const Key('receive-1')));
    for (var i = 0; i < 10; i++) { await t.pump(const Duration(milliseconds: 100)); }
    final field = find.byKey(const Key('receiveExpiry'));
    expect(field, findsOneWidget);
    expect(t.widget(field), isNot(isA<TextField>()));
    await t.tap(field);
    await t.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
  });
}
