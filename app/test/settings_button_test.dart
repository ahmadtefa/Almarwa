import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/menu_prefs.dart';
import 'package:almarwa_lite/screens/settings.dart';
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
  if (p == '/activities') return _j({'activities': [{'id': 1, 'name': 'المحل'}], 'current': 1, 'multiple': false});
  if (p == '/license') return _j({'mode': 'licensed'});
  if (p == '/profile/photo') return _j({'data': null});
  if (p == '/settings') return _j({'shopName': 'المروه لايت', 'receiptFooter': 'شكراً لزيارتكم', 'maxDiscountPct': '10', 'shopAddress': '', 'shopPhone': '', 'cashierReturnMaxPiasters': '50000', 'returnWindowHours': '24', 'cashierSeesDrawer': '1', 'drawerAutoOpen': '0', 'minMarginPct': '10', 'drawerPrinter': '', 'vatPct': '0'});
  if (p == '/settings/logo') return _j({'data': null});
  if (p == '/alerts') return _j({'count': 0});
  return _j([]);
}

Future<void> _pump(WidgetTester t, Api api) async {
  final old = FlutterError.onError;
  FlutterError.onError = (d) { if (!'${d.exception}'.contains('overflowed')) old?.call(d); };
  addTearDown(() => FlutterError.onError = old);
  t.view.physicalSize = const Size(1280, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Shell(api: api, onLogout: () {}),
  ));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('owner: a fixed settings gear is always one click in the top bar', (t) async {
    SharedPreferences.setMockInitialValues({'menuPos': 'top'});
    final api = Api('http://x', client: MockClient(_handle))..token = 't'..role = 'OWNER';
    await _pump(t, api);
    expect(find.byKey(const Key('settingsBtn')), findsOneWidget);
    await t.tap(find.byKey(const Key('settingsBtn')));
    await t.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets('cashier: no settings gear', (t) async {
    SharedPreferences.setMockInitialValues({'menuPos': 'top'});
    final api = Api('http://x', client: MockClient(_handle))..token = 't'..role = 'CASHIER';
    await _pump(t, api);
    expect(find.byKey(const Key('settingsBtn')), findsNothing);
  });

  testWidgets('overflowing top bar shows a more chevron that scrolls to the hidden items', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(500, 300);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Directionality(textDirection: TextDirection.rtl, child: Column(children: [
      TopMenuBar(items: const [
        ('البيع', Icons.home), ('الأصناف', Icons.list), ('المخزون', Icons.list), ('الوردية', Icons.list),
        ('الشراء', Icons.list), ('فواتير البيع', Icons.list), ('التنبيهات', Icons.list), ('التقارير', Icons.list),
        ('المصروفات', Icons.list), ('العملاء', Icons.list), ('الموردون', Icons.list), ('سجل العمليات', Icons.list),
        ('المستخدمون', Icons.list), ('الإعدادات', Icons.settings),
      ], selected: 0, onSelect: (_) {}),
    ])))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('menuMore')), findsOneWidget);
    expect(find.byKey(const Key('nav-الإعدادات')), findsNothing); // scrolled out of view
    await t.tap(find.byKey(const Key('menuMore')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('nav-الإعدادات')), findsOneWidget);
    expect(find.byKey(const Key('menuMore')), findsNothing); // at the end now
  });
}
