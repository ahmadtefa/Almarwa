import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/login.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The login screen keeps a frame or two pending; bounded pumps settle the mock network without hanging.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) { await t.pump(const Duration(milliseconds: 100)); }
}

http.Response _json(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  bool done = false;
  Map<String, dynamic>? switchBody;
  late Api api;

  setUp(() {
    done = false;
    switchBody = null;
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/auth/switch-users') return _json([{'id': 7, 'fullName': 'منى'}, {'id': 9, 'fullName': 'كريم'}]);
      if (p == '/auth/switch' && req.method == 'POST') {
        switchBody = jsonDecode(req.body) as Map<String, dynamic>;
        if (switchBody!['pin'] == '2468') {
          return _json({'token': 'tok', 'role': 'CASHIER', 'name': 'منى', 'perms': ['sell', 'return']}, 201);
        }
        return _json({'message': 'الـ PIN غلط. جرّب تاني.'}, 401);
      }
      if (p == '/settings') return _json({'shopName': 'المحل'});
      return _json([]);
    });
    api = Api('http://x', client: client);
  });

  Widget app() => MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: LoginScreen(api: api, onDone: () => done = true)),
      );

  testWidgets('أسماء اللي ليهم PIN بتظهر على شاشة الدخول، والدخول بالـ PIN بيفتح جلسة', (t) async {
    await t.pumpWidget(app());
    await _settle(t);
    expect(find.text('منى'), findsOneWidget);
    expect(find.text('كريم'), findsOneWidget);
    await t.tap(find.byKey(const Key('switchTile-7')));
    await _settle(t);
    await t.enterText(find.byKey(const Key('pinField')), '2468');
    await t.tap(find.byKey(const Key('pinGo')));
    await _settle(t);
    expect(switchBody, {'userId': 7, 'pin': '2468'});
    expect(api.token, 'tok');
    expect(api.name, 'منى');
    expect(done, isTrue);
  });

  testWidgets('PIN غلط: الرسالة بتقول المشكلة والجلسة مبتتفتحش', (t) async {
    await t.pumpWidget(app());
    await _settle(t);
    await t.tap(find.byKey(const Key('switchTile-9')));
    await _settle(t);
    await t.enterText(find.byKey(const Key('pinField')), '0000');
    await t.tap(find.byKey(const Key('pinGo')));
    await _settle(t);
    expect(find.text('الـ PIN غلط. جرّب تاني.'), findsOneWidget);
    expect(done, isFalse);
    expect(api.token, isNull);
  });
}
