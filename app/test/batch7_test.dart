import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/items.dart';
import 'package:almarwa_lite/screens/purchases.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response js(Object o, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

Map<String, dynamic> row(int id) => {'id': id, 'name': 'صنف $id', 'barcode': null, 'stock': 1, 'unitType': 'PIECE', 'pricePiasters': 1000, 'costPiasters': 500, 'minStock': 0};

void main() {
  testWidgets('purchase invoice: supplier number, due date, charges and a line discount reach the server', (t) async {
    t.view.physicalSize = const Size(1700, 1100); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    Map<String, dynamic>? sent;
    final client = MockClient((req) async {
      if (req.url.path == '/parties') return js([{'id': 3, 'name': 'مورد النور'}]);
      if (req.url.path == '/items') return js([{'id': 7, 'name': 'شاي', 'pricePiasters': 2000, 'costPiasters': 1500, 'stock': 10, 'unitType': 'PIECE', 'units': []}]);
      if (req.url.path == '/purchases' && req.method == 'POST') { sent = jsonDecode(req.body) as Map<String, dynamic>; return js({'number': 12}, 201); }
      if (req.url.path == '/purchases') return js([]);
      return js([]);
    });
    final api = Api('http://x', client: client)..token = 't';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: PurchasesScreen(api: api))));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const Key('newPurchase')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('pSupplierNo')), 'A-991');
    await t.enterText(find.byKey(const Key('pCharges')), '25');
    await t.enterText(find.byKey(const Key('pChargesLabel')), 'نقل');
    await t.pumpAndSettle();

    await t.tap(find.byKey(const Key('pItem')));
    await t.pumpAndSettle();
    await t.tap(find.text('شاي').last);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('pQty')), '4');
    await t.enterText(find.byKey(const Key('pCost')), '15');
    await t.enterText(find.byKey(const Key('pLineDisc')), '5');
    await t.tap(find.byKey(const Key('pAdd')));
    await t.pumpAndSettle();

    expect(find.textContaining('80.00'), findsWidgets);

    await t.tap(find.byKey(const Key('pSave')));
    await t.pumpAndSettle();
    expect(sent, isNotNull);
    expect(sent!['supplierInvoiceNo'], 'A-991');
    expect(sent!['chargesPiasters'], 2500);
    expect(sent!['chargesLabel'], 'نقل');
    final line = (sent!['lines'] as List).first as Map<String, dynamic>;
    expect(line['qty'], 4);
    expect(line['costPiasters'], 1500);
    expect(line['lineDiscountPiasters'], 500);
  });

  testWidgets('items list pages past 500 instead of cutting off', (t) async {
    t.view.physicalSize = const Size(1280, 1000); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final offsets = <String>[];
    final client = MockClient((req) async {
      if (req.url.path == '/items') {
        final off = int.parse(req.url.queryParameters['offset'] ?? '0');
        offsets.add('$off');
        if (off == 0) return js([for (var i = 0; i < 500; i++) row(i + 1)]);
        return js([row(501), row(502)]);
      }
      return js([]);
    });
    final api = Api('http://x', client: client)..token = 't';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: ItemsScreen(api: api))));
    await t.pumpAndSettle();
    expect(offsets, containsAll(['0', '500']));
    expect(find.byKey(const Key('itemsCount')), findsOneWidget);
    expect(find.text('عدد الأصناف المعروضة: 502'), findsOneWidget);
    expect(find.textContaining('معروض أول 500'), findsNothing);
  });

  testWidgets('items screen shows the import, export and template doors for a user who may edit items', (t) async {
    t.view.physicalSize = const Size(1280, 1000); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async => req.url.path == '/items' ? js([row(1)]) : js([]));
    final api = Api('http://x', client: client)..token = 't';
    api.applySession({'token': 't', 'role': 'MANAGER', 'name': 'مدير'});
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: ItemsScreen(api: api))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('importItems')), findsOneWidget);
    expect(find.byKey(const Key('exportItems')), findsOneWidget);
    expect(find.byKey(const Key('templateItems')), findsOneWidget);
  });
}
