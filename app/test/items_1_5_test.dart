import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/print_actions.dart';
import 'package:almarwa_lite/screens/cashier.dart';
import 'package:almarwa_lite/screens/stock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response js(Object o, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  testWidgets('auto print is ON by default and the Settings choice is remembered', (t) async {
    SharedPreferences.setMockInitialValues({});
    expect((await PrintPrefs.load()).autoPrint, true);
    final p = PrintPrefs(autoPrint: false);
    await p.save();
    expect((await PrintPrefs.load()).autoPrint, false);
  });

  testWidgets('cashier: pick a category, then tap the item under it', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    String? asked;
    final client = MockClient((req) async {
      if (req.url.path == '/categories') return js([{'id': 1, 'name': 'مشروبات'}, {'id': 2, 'name': 'حلويات'}]);
      if (req.url.path == '/items') {
        asked = req.url.queryParameters['categoryId'];
        return js([{'id': 7, 'name': 'شاي ليبتون', 'pricePiasters': 1500, 'stock': 5, 'unitType': 'PIECE', 'units': []}]);
      }
      return js([]);
    });
    final api = Api('http://x', client: client)..token = 't';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: CashierScreen(api: api))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cat-2')), findsOneWidget);
    await t.tap(find.byKey(const Key('cat-1')));
    await t.pumpAndSettle();
    expect(asked, '1');
    expect(find.text('شاي ليبتون'), findsOneWidget);
    await t.tap(find.text('شاي ليبتون'));
    await t.pumpAndSettle();
    expect(find.textContaining('أصناف التصنيف'), findsOneWidget); // list stays open to add more
  });

  testWidgets('stock list refreshes by itself after an item is added', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final items = <Map<String, dynamic>>[{'id': 1, 'name': 'صنف قديم', 'stock': 3, 'unitType': 'PIECE'}];
    final client = MockClient((req) async {
      if (req.url.path == '/items' && req.method == 'GET') return js(items);
      if (req.url.path == '/items' && req.method == 'POST') { items.add({'id': 2, 'name': 'صنف جديد', 'stock': 0, 'unitType': 'PIECE'}); return js({'id': 2}, 201); }
      return js([]);
    });
    final api = Api('http://x', client: client)..token = 't';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: StockScreen(api: api))));
    await t.pumpAndSettle();
    expect(find.text('صنف جديد'), findsNothing);
    await api.post('/items', {'name': 'صنف جديد'});
    await t.pumpAndSettle();
    expect(find.text('صنف جديد'), findsOneWidget);
  });
}
