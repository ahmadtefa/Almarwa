import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/items.dart';
import 'package:almarwa_lite/screens/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

Future<http.Response> _handle(http.Request r) async {
  final p = r.url.path;
  if (p == '/activities') return _j({'activities': [{'id': 1, 'name': 'شنط وجزم'}], 'current': 1, 'multiple': true});
  if (p == '/license') return _j({'mode': 'licensed'});
  if (p == '/profile/photo') return _j({'data': null});
  if (p == '/settings') return _j({'shopName': 'المروه لايت', 'receiptFooter': 'شكراً لزيارتكم', 'maxDiscountPct': '10', 'shopAddress': '', 'shopPhone': '', 'cashierReturnMaxPiasters': '50000', 'returnWindowHours': '24', 'cashierSeesDrawer': '1', 'drawerAutoOpen': '0', 'minMarginPct': '10', 'drawerPrinter': '', 'vatPct': '0'});
  if (p == '/settings/logo') return _j({'data': null});
  if (p == '/alerts') return _j({'count': 0});
  return _j([]);
}

Future<void> _pump(WidgetTester t, Api api, Size size) async {
  final old = FlutterError.onError;
  FlutterError.onError = (d) { if (!'${d.exception}'.contains('overflowed')) old?.call(d); };
  addTearDown(() => FlutterError.onError = old);
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Shell(api: api, onLogout: () {}),
  ));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('a phone gets one menu button, and it opens every screen', (t) async {
    SharedPreferences.setMockInitialValues({'menuPos': 'top'});
    final api = Api('http://x', client: MockClient(_handle))..token = 't'..role = 'OWNER';
    await _pump(t, api, const Size(390, 844));

    // الشاشات نفسها مالهاش مكان في الهيدر، فزرار القايمة هو الطريق
    expect(find.byKey(const Key('menuBtn')), findsOneWidget);
    expect(find.byKey(const Key('nav-الأصناف')), findsNothing);

    await t.tap(find.byKey(const Key('menuBtn')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('nav-الأصناف')), findsOneWidget);
    expect(find.byKey(const Key('nav-البيع')), findsOneWidget);

    await t.tap(find.byKey(const Key('nav-الأصناف')));
    await t.pumpAndSettle();
    expect(find.byType(ItemsScreen), findsOneWidget);
    expect(find.byKey(const Key('nav-الأصناف')), findsNothing); // الدرج قفل بعد الاختيار
  });

  testWidgets('a wide shop PC keeps the menu where it was, with no menu button', (t) async {
    SharedPreferences.setMockInitialValues({'menuPos': 'top'});
    final api = Api('http://x', client: MockClient(_handle))..token = 't'..role = 'OWNER';
    await _pump(t, api, const Size(1280, 900));
    expect(find.byKey(const Key('menuBtn')), findsNothing);
    expect(find.byKey(const Key('nav-الأصناف')), findsOneWidget);
    expect(find.byKey(const Key('logout')), findsOneWidget);
  });
}
