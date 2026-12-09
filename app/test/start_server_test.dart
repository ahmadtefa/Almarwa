import 'dart:convert';
import 'dart:io';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/login.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) { await t.pump(const Duration(milliseconds: 100)); }
}

void main() {
  group('مسار السيرفر المحلي', () {
    test('بيلاقي المشغّل جنب البرنامج لما يكون متثبت', () {
      final p = serverLauncherPath(r'C:\Program Files\AlmarwaLite\almarwa_lite.exe', exists: (_) => true);
      expect(p, isNotNull);
      expect(p, endsWith('server${Platform.pathSeparator}start-server.vbs'));
    });

    test('بيرجع فاضي لما السيرفر مش متثبت', () {
      expect(serverLauncherPath(r'C:\Program Files\AlmarwaLite\almarwa_lite.exe', exists: (_) => false), isNull);
    });

    test('لو السيرفر مش متثبت الرسالة بتقول يتعمل ايه، مش ملف سجل', () async {
      final msg = await startLocalServer(exePath: r'C:\Program Files\AlmarwaLite\almarwa_lite.exe', exists: (_) => false);
      expect(msg, serverNotInstalledText);
      expect(msg, contains('تثبيت السيرفر على هذا الجهاز'));
      expect(msg, isNot(contains('ملف السجل')));
    });

    test('لما يكون متثبت بيشغّل wscript على المشغّل', () async {
      final calls = <List<String>>[];
      final msg = await startLocalServer(
        exePath: r'C:\Program Files\AlmarwaLite\almarwa_lite.exe',
        exists: (_) => true,
        run: (a, b) async { calls.add([a, ...b]); return 0; },
      );
      expect(msg, isNull);
      expect(calls.single.first, 'wscript.exe');
      expect(calls.single.last, endsWith('start-server.vbs'));
    });
  });

  testWidgets('شاشة الدخول بتعرض «تشغيل السيرفر» لما السيرفر المحلي مابيردّش', (t) async {
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async => throw const SocketException('refused'));
    final api = Api('http://localhost:3100', client: client);
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: LoginScreen(api: api, onDone: () {})),
    ));
    await _settle(t);
    await t.enterText(find.byKey(const Key('user')), 'owner');
    await t.enterText(find.byKey(const Key('pass')), 'secret1');
    await t.tap(find.byKey(const Key('loginBtn')));
    await _settle(t);
    expect(find.byKey(const Key('startServer')), findsOneWidget);
    expect(find.text('تشغيل السيرفر'), findsOneWidget);
  });
}
