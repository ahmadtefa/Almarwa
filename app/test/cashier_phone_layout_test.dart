import 'dart:convert';

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/cashier.dart';
import 'package:almarwa_lite/scroll_area.dart';
import 'package:almarwa_lite/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const label = 'عبوة لبن كاملة الدسم بحجم عائلي';
  const product = {'id': 1, 'name': label, 'pricePiasters': 123456789, 'unitType': 'PIECE', 'stock': 9};
  for (final size in [const Size(390, 844), const Size(320, 600), const Size(1366, 768)]) {
    testWidgets('cashier ${size.width}×${size.height}: product, cart, total and pay remain reachable', (t) async {
      SharedPreferences.setMockInitialValues({});
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final api = Api('http://fixture', client: MockClient((r) async {
        final Object data = switch (r.url.path) {
          '/items/barcode/111111' => product,
          '/items' || '/items/quick' => [product],
          '/settings' => {'shopName': 'المحل'},
          '/categories' => [{'id': 1, 'name': 'ألبان وأجبان'}],
          _ => [],
        };
        return http.Response.bytes(utf8.encode(jsonEncode(data)), 200,
          headers: {'content-type': 'application/json; charset=utf-8'});
      }))..token = 'test'..role = 'OWNER';
      await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates, theme: buildTheme(Brightness.light),
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.25)), child: child!),
        home: Scaffold(body: Column(children: [const SizedBox(height: 78),
          Expanded(child: MinSizeScroll(minH: size.width < 700 ? 0 : 560, child: CashierScreen(api: api, showCamera: true))),
        ]))));
      await t.pumpAndSettle();
      final phone = size.width < 700;
      if (phone) {
        await t.tap(find.byKey(const Key('phoneProducts')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('phoneCategory')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('cat-1')));
        await t.pumpAndSettle();
        final card = find.byKey(const Key('phoneProduct-1'));
        expect(card, findsOneWidget);
        await t.ensureVisible(card);
        await t.pumpAndSettle();
        expect(card.hitTestable(), findsOneWidget, reason: "product ${t.getRect(card)} vs ${t.getRect(find.byKey(const Key('phoneCatalog')))}");
        final r = t.getRect(card);
        expect(r.width, greaterThan(size.width * .90));
        expect(r.left, greaterThanOrEqualTo(0));
        expect(r.right, lessThanOrEqualTo(size.width));
        expect(find.textContaining('1,234,567.89'), findsOneWidget);
        await t.tap(card);
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('phoneInvoice')));
      } else {
        await t.tap(find.byKey(const Key('quick0')));
      }
      await t.pumpAndSettle();
      expect(find.byKey(const Key('line0')).hitTestable(), findsOneWidget);
      expect(find.byKey(const Key('payBtn')).hitTestable(), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const Key('total'))).data, '1,234,567.89');
      expect(t.takeException(), isNull);
    });
  }
}
