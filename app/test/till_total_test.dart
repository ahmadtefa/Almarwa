import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/cashier.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

Object _data(String p) {
  if (p == '/settings') return {'shopName': 'المروه لايت', 'receiptFooter': 'شكرا', 'maxDiscountPct': '10'};
  if (p == '/settings/logo') return {'data': null};
  if (p == '/categories') return [];
  if (p == '/items/barcode/6220000000001') return {'id': 1, 'name': 'شاي ليبتون', 'barcode': '6220000000001', 'pricePiasters': 8500, 'costPiasters': 6000, 'wholesalePricePiasters': 7000, 'unitType': 'PIECE', 'stock': 61, 'units': []};
  if (p.startsWith('/items')) return [{'id': 1, 'name': 'شاي ليبتون', 'barcode': '6220000000001', 'pricePiasters': 8500, 'costPiasters': 6000, 'wholesalePricePiasters': 7000, 'unitType': 'PIECE', 'stock': 61, 'units': []}];
  return [];
}

void main() {
  /// The cashier must never see 0.00 due on a cart with a line in it: the number on the panel and the
  /// number inside the payment dialog are the same number, and both come from the cart itself.
  testWidgets('the panel total and the payment dialog total both show the cart total', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async => _j(_data(r.url.path))))..token = 't'..role = 'OWNER'..perms = ['sell'];
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: CashierScreen(api: api)),
    ));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('scan')), '6220000000001');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    final panel = t.widget<Text>(find.byKey(const Key('total')));
    expect(panel.data, '85.00', reason: 'the panel must show what is due');
    await t.tap(find.textContaining('دفع').first);
    await t.pumpAndSettle();
    expect(find.text('الإجمالي 85.00'), findsOneWidget, reason: 'the dialog must show the same total');
  });
}
