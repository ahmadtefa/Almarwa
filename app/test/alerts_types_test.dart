import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/alerts.dart';
import 'package:almarwa_lite/screens/stock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response js(Object o, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  testWidgets('التنبيهات مقسومة: النواقص لوحدها وحد الطلب لوحده', (t) async {
    t.view.physicalSize = const Size(1000, 1400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    Map<String, dynamic> row(int? id, int itemId, String name, String kind, int stock, int min, String? sup) => {
      'id': id, 'kind': kind, 'item': {'id': itemId, 'name': name, 'unitType': 'PIECE', 'shelf': null},
      'stock': stock, 'minStock': min, 'suggestedQty': min * 2 - stock > 0 ? min * 2 - stock : 1, 'supplierName': sup};
    final api = Api('http://x', client: MockClient((req) async {
      if (req.url.path == '/alerts') return js({'count': 3, 'counts': {'out': 2, 'low': 1}, 'rows': [
        row(null, 11, 'لبن جهينة', 'OUT', 0, 0, null),
        row(5, 12, 'جبنة رومي', 'OUT', 0, 3, 'مورد أ'),
        row(6, 13, 'سكر', 'LOW', 2, 10, 'مورد أ'),
      ]});
      return js([]);
    }))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: AlertsScreen(api: api))));
    await t.pumpAndSettle();

    expect(find.byKey(const Key('alertsCounts')), findsOneWidget);
    expect(find.text('نواقص 2  -  وصلت حد الطلب 1'), findsOneWidget);
    expect(find.byKey(const Key('section-out')), findsOneWidget);
    expect(find.byKey(const Key('section-low')), findsOneWidget);
    expect(find.text('نواقص: أصناف خلصت من المخزون (2)'), findsOneWidget);
    expect(find.text('وصلت حد الطلب (1)'), findsOneWidget);
    // الصنف اللي خلص ومالوش تنبيه مفتوح: بيتعرض بس مفيش إخفاء (يتقفل بالاستلام)
    expect(find.byKey(const Key('out-11')), findsOneWidget);
    expect(find.byKey(const Key('dismiss-5')), findsOneWidget);
    expect(find.byKey(const Key('dismiss-6')), findsOneWidget);
    // التنبيه اللي وصل حد الطلب لسه بيتجمع بالمورد
    expect(find.byKey(const Key('group-مورد أ')), findsOneWidget);
  });

  testWidgets('رد قديم من غير نوع: اللي رصيده صفر يتحسب ناقص', (t) async {
    t.view.physicalSize = const Size(1000, 1400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((req) async {
      if (req.url.path == '/alerts') return js({'count': 2, 'rows': [
        {'id': 1, 'item': {'id': 1, 'name': 'شاي', 'unitType': 'PIECE'}, 'stock': 0, 'minStock': 2, 'suggestedQty': 4, 'supplierName': null},
        {'id': 2, 'item': {'id': 2, 'name': 'بن', 'unitType': 'PIECE'}, 'stock': 1, 'minStock': 2, 'suggestedQty': 3, 'supplierName': null},
      ]});
      return js([]);
    }))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: AlertsScreen(api: api))));
    await t.pumpAndSettle();
    expect(find.text('نواقص 1  -  وصلت حد الطلب 1'), findsOneWidget);
    expect(find.byKey(const Key('out-1')), findsOneWidget);
  });

  testWidgets('مركز التنبيهات على شاشة ضيقة ٣٦٠ بكسل من غير قص', (t) async {
    t.view.physicalSize = const Size(360, 800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    Map<String, dynamic> row(int? id, int itemId, String name, String kind, int stock, int min, String? sup) => {
      'id': id, 'kind': kind, 'item': {'id': itemId, 'name': name, 'unitType': 'PIECE', 'shelf': 'رف'}, 'stock': stock, 'minStock': min,
      'suggestedQty': min * 2 - stock > 0 ? min * 2 - stock : 1, 'supplierName': sup};
    final api = Api('http://x', client: MockClient((req) async {
      if (req.url.path == '/alerts') return js({'count': 3, 'counts': {'out': 1, 'low': 2}, 'rows': [
        row(null, 1, 'لبن جهينة كامل الدسم ١ لتر', 'OUT', 0, 0, null),
        row(2, 2, 'سكر كيلو', 'LOW', 2, 10, 'مورد البقالة'),
        row(3, 3, 'زيت عافية ٨٠٠ مل', 'LOW', 3, 12, null),
      ]});
      return js([]);
    }))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: AlertsScreen(api: api))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('section-out')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('شاشة المخزون: سطر أرقام قصير وزر يفتح التنبيهات', (t) async {
    t.view.physicalSize = const Size(360, 800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((req) async {
      if (req.url.path == '/items') return js([
        {'id': 1, 'name': 'لبن', 'unitType': 'PIECE', 'stock': 0, 'minStock': 0, 'active': true},
        {'id': 2, 'name': 'سكر', 'unitType': 'PIECE', 'stock': 2, 'minStock': 10, 'active': true},
        {'id': 3, 'name': 'شاي', 'unitType': 'PIECE', 'stock': 40, 'minStock': 5, 'active': true},
      ]);
      if (req.url.path == '/stock/low') return js([
        {'id': 1, 'name': 'لبن', 'stock': 0, 'minStock': 0, 'alertOpen': false},
        {'id': 2, 'name': 'سكر', 'stock': 2, 'minStock': 10, 'alertOpen': true},
      ]);
      return js([]);
    }))..token = 't'..role = 'OWNER';
    var opened = 0;
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: StockScreen(api: api, onOpenAlerts: () => opened++))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('lowBannerCounts')), findsOneWidget);
    expect(find.text('نواقص: 1  -  تحت حد الطلب: 1'), findsOneWidget);
    // مفيش حيطة أسماء في البانر
    expect(find.textContaining('أصناف تحت حد الطلب:'), findsNothing);
    await t.tap(find.byKey(const Key('openAlertsFromStock'))); await t.pumpAndSettle();
    expect(opened, 1);
    expect(t.takeException(), isNull);
  });
}
