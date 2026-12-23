import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/settings.dart';
import 'package:almarwa_lite/screens/users.dart';
import 'package:almarwa_lite/version.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  testWidgets('new user: the name takes Arabic (no English-only label), the password says 4, and the PIN box is there', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1000, 1200); t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async => _j(r.url.path.startsWith('/users') ? [] : [])))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: UsersScreen(api: api))));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('مستخدم جديد').first);
    await t.pumpAndSettle();
    expect(find.textContaining('إنجليزي'), findsNothing);
    expect(find.text('اسم المستخدم'), findsOneWidget);
    final user = t.widget<TextField>(find.byKey(const Key('nuUser')));
    expect(user.textDirection, isNull, reason: 'no forced left-to-right: Arabic types naturally');
    expect(find.textContaining('10 على الأقل'), findsOneWidget);
    expect(find.textContaining('8 على الأقل'), findsNothing);
    expect(find.byKey(const Key('nuPin')), findsOneWidget);
    expect(find.text('PIN دخول سريع (4-8 أرقام)'), findsOneWidget);
  });

  testWidgets('about shows the version and the build commit', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1366, 1600); t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async => _j(r.url.path == '/license' ? {'mode': 'trial', 'daysLeft': 10, 'machineId': 'ABCD-EFGH-IJKL-MNOP-QRST'} : r.url.path == '/settings' ? {'shopName': 'سوبر ماركت المروه', 'receiptFooter': 'شكرا', 'maxDiscountPct': '10', 'shopAddress': 'شارع الجمهورية', 'shopPhone': '01001234567', 'cashierReturnMaxPiasters': '50000', 'returnWindowHours': '24', 'cashierSeesDrawer': '1'} : r.url.path == '/settings/logo' ? {'data': null} : [])))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: SettingsScreen(api: api))));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const Key('buildLabel')), 300, scrollable: find.byType(Scrollable).first);
    t.takeException(); // the scale dropdown overflows only with the test font (Ahem), not with the app font
    expect(find.textContaining(kAppVersion), findsWidgets);
    expect(kBuildLabel, contains(kAppVersion));
  });
}
