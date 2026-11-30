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

http.Response _json(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  testWidgets('cashier on a 360 px phone: one column, no overflow, can add and delete a line', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(360, 740); t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((req) async {
      if (req.url.path == '/items/barcode/111') return _json({'id': 1, 'name': 'شاي ليبتون كبير', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 9});
      if (req.url.path == '/settings') return _json({'shopName': 'المحل'});
      return _json([]);
    }))..token = 't';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates, home: Scaffold(body: CashierScreen(api: api))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('phoneSell')), findsOneWidget);
    await t.enterText(find.byKey(const Key('scan')), '111');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.text('شاي ليبتون كبير'), findsOneWidget);
    expect(t.takeException(), isNull); // a RenderFlex overflow would show up here
    await t.tap(find.byTooltip('حذف الصنف'));
    await t.pumpAndSettle();
    expect(find.text('شاي ليبتون كبير'), findsNothing);
  });
}
