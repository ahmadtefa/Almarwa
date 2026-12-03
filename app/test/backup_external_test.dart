import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/settings.dart';
import 'package:almarwa_lite/screens/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

http.Response _handle(http.Request r, {Map<String, dynamic>? status}) {
  final p = r.url.path;
  if (p == '/activities') return _j({'activities': [{'id': 1, 'name': 'المحل'}], 'current': 1, 'multiple': false});
  if (p == '/license') return _j({'mode': 'licensed'});
  if (p == '/profile/photo') return _j({'data': null});
  if (p == '/settings') return _j({'shopName': 'المروه لايت', 'receiptFooter': 'شكراً لزيارتكم', 'maxDiscountPct': '10', 'shopAddress': '', 'shopPhone': '', 'cashierReturnMaxPiasters': '50000', 'returnWindowHours': '24', 'cashierSeesDrawer': '1', 'drawerAutoOpen': '0', 'minMarginPct': '10', 'drawerPrinter': '', 'vatPct': '0', 'backupExternalDir': ''});
  if (p == '/settings/logo') return _j({'data': null});
  if (p == '/alerts') return _j({'count': 0});
  if (p == '/backup/status') return _j(status ?? {'folder': 'C:/AlmarwaLite/backups', 'keep': 7, 'daily': true, 'externalDir': '', 'lastError': null});
  if (p == '/backup') return _j([]);
  return _j([]);
}

Future<void> _pump(WidgetTester t, Api api) async {
  final old = FlutterError.onError;
  FlutterError.onError = (d) { if (!'${d.exception}'.contains('overflowed')) old?.call(d); };
  addTearDown(() => FlutterError.onError = old);
  t.view.physicalSize = const Size(1280, 6000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Shell(api: api, onLogout: () {}),
  ));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('settingsBtn')));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('النسخة اليومية على فلاشة: الخيار ظاهر ومقفول لحد ما يختار فولدر', (t) async {
    SharedPreferences.setMockInitialValues({'menuPos': 'top'});
    final api = Api('http://x', client: MockClient((r) async => _handle(r)))..token = 't'..role = 'OWNER';
    await _pump(t, api);
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.byKey(const Key('pickExtDir')), findsOneWidget);
    expect(find.textContaining('مش متظبط: النسخ بتتحفظ على الجهاز بس'), findsOneWidget);
    expect(find.byKey(const Key('clearExtDir')), findsNothing);
    expect(find.byKey(const Key('extDirError')), findsNothing);
  });

  testWidgets('فلاشة مش متوصلة: التنبيه بالعربي ظاهر في الإعدادات', (t) async {
    SharedPreferences.setMockInitialValues({'menuPos': 'top'});
    final api = Api('http://x', client: MockClient((r) async => _handle(r, status: {
      'folder': 'C:/AlmarwaLite/backups', 'keep': 7, 'daily': true, 'externalDir': 'E:/نسخ',
      'lastExternalError': 'الفولدر «E:/نسخ» مش موجود (الفلاشة مش متوصلة؟). وصّلها أو اختار فولدر تاني من الإعدادات.',
    })))..token = 't'..role = 'OWNER';
    await _pump(t, api);
    expect(find.textContaining('الفولدر الخارجي: E:/نسخ'), findsOneWidget);
    expect(find.byKey(const Key('extDirError')), findsOneWidget);
    expect(find.textContaining('الفلاشة مش متوصلة'), findsOneWidget);
    expect(find.byKey(const Key('clearExtDir')), findsOneWidget);
  });
}
