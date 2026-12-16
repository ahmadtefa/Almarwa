import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/alerts.dart';
import 'package:almarwa_lite/screens/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

/// الشريط العلوي: جرس التنبيهات ظاهر في كل الشاشات، وعليه العدد الحقيقي، وبيختفي مع الصلاحية.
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

http.Response _handle(http.Request r) {
  final p = r.url.path;
  if (p == '/activities') return _j({'activities': [{'id': 1, 'name': 'المحل'}], 'current': 1, 'multiple': false});
  if (p == '/license') return _j({'mode': 'licensed'});
  if (p == '/profile/photo') return _j({'data': null});
  if (p == '/settings') return _j({'shopName': 'المروه لايت', 'labelCodeLen': '6'});
  if (p == '/settings/logo') return _j({'data': null});
  if (p == '/alerts') return _j({'count': 3, 'counts': {'out': 2, 'low': 1}, 'rows': [
    {'id': 1, 'kind': 'OUT', 'item': {'id': 5, 'name': 'سكر', 'unitType': 'PIECE'}, 'stock': 0, 'minStock': 2, 'suggestedQty': 4},
    {'id': 2, 'kind': 'OUT', 'item': {'id': 6, 'name': 'شاي', 'unitType': 'PIECE'}, 'stock': -1, 'minStock': 3, 'suggestedQty': 7},
    {'id': 3, 'kind': 'LOW', 'item': {'id': 7, 'name': 'زيت', 'unitType': 'PIECE'}, 'stock': 1, 'minStock': 5, 'suggestedQty': 9},
  ]});
  if (p == '/alerts/history') return _j([]);
  if (p == '/loyalty/events') return _j([]);
  return _j([]);
}

void main() {
  testWidgets('جرس التنبيهات: ظاهر، عليه العدد الحقيقي، وبيفتح شاشة التنبيهات', (t) async {
    SharedPreferences.setMockInitialValues({});
    final api = Api('http://x', client: MockClient((r) async => _handle(r)));
    api.applySession({'token': 't', 'role': 'OWNER', 'name': 'صاحب المحل'});
    await _pump(t, api);

    final bell = find.byKey(const Key('alertsBell'));
    expect(bell, findsOneWidget);
    expect(find.byKey(const Key('alertsBadge')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('alertsBadge')), matching: find.text('3')), findsOneWidget);

    await t.tap(bell);
    await t.pumpAndSettle();
    expect(find.byType(AlertsScreen), findsOneWidget);
    expect(find.text('سكر'), findsOneWidget);
  });

  testWidgets('من غير صلاحية التنبيهات مفيش جرس أصلاً', (t) async {
    SharedPreferences.setMockInitialValues({});
    final api = Api('http://x', client: MockClient((r) async => _handle(r)));
    api.applySession({'token': 't', 'role': 'CASHIER', 'name': 'كاشير'});
    await _pump(t, api);
    expect(find.byKey(const Key('alertsBell')), findsNothing);
    expect(api.can('purchase'), isFalse);
  });

  testWidgets('شاشة ضيقة ٣٦٠ بكسل: الجرس بيدخل الشريط من غير قص', (t) async {
    SharedPreferences.setMockInitialValues({});
    final api = Api('http://x', client: MockClient((r) async => _handle(r)));
    api.applySession({'token': 't', 'role': 'OWNER', 'name': 'صاحب المحل'});
    t.view.physicalSize = const Size(360, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Shell(api: api, onLogout: () {}),
    ));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('alertsBell')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('مفيش تنبيهات: الجرس موجود من غير شارة', (t) async {
    SharedPreferences.setMockInitialValues({});
    final api = Api('http://x', client: MockClient((r) async {
      if (r.url.path == '/alerts') return _j({'count': 0, 'rows': []});
      return _handle(r);
    }));
    api.applySession({'token': 't', 'role': 'MANAGER', 'name': 'مدير'});
    await _pump(t, api);
    expect(find.byKey(const Key('alertsBell')), findsOneWidget);
    expect(find.byKey(const Key('alertsBadge')), findsNothing);
  });
}
