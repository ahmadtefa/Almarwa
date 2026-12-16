import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/users.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

/// توكن شكله زي الحقيقي، عشان الشاشة تعرف رقم المستخدم الحالي من الـsub.
String _token(int id) {
  String b64(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${b64({'alg': 'HS256'})}.${b64({'sub': id, 'role': 'OWNER'})}.sig';
}

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates, home: Scaffold(body: child));

void main() {
  // شاشة الإعدادات عريضة بطبعها؛ في الاختبار بخط النظام الافتراضي بتطلع تحذيرات تخطيط مش متعلقة بالمنطق
  setUp(() {
    final old = FlutterError.onError;
    FlutterError.onError = (d) { if (!'${d.exception}'.contains('overflowed')) old?.call(d); };
    addTearDown(() => FlutterError.onError = old);
  });

  testWidgets('another owner password cannot be set from the users screen, and the screen says why', (t) async {
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      if (req.url.path == '/users') return _j([
        {'id': 1, 'username': 'admin', 'fullName': 'أحمد', 'role': 'OWNER', 'job': 'OWNER', 'perms': <String>[], 'active': true, 'mustChangePassword': false, 'hasBadge': false},
        {'id': 2, 'username': 'son', 'fullName': 'محمود', 'role': 'OWNER', 'job': 'OWNER', 'perms': <String>[], 'active': true, 'mustChangePassword': false, 'hasBadge': false},
      ]);
      return _j([]);
    });
    final api = Api('http://x', client: client)..token = _token(1)..role = 'OWNER';
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(UsersScreen(api: api)));
    await t.pumpAndSettle();

    // مالك تاني: مفيش خانة كلمة مرور، وفي سطر بيقول السبب
    await t.tap(find.descendant(of: find.byKey(const Key('user-son')), matching: find.byIcon(Icons.edit)));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('ownerPasswordLocked')), findsOneWidget);
    expect(find.textContaining('كلمة مرور جديدة'), findsNothing);
    await t.tap(find.text('إلغاء'));
    await t.pumpAndSettle();

    // أنا المالك: الخانة موجودة عادي
    await t.tap(find.descendant(of: find.byKey(const Key('user-admin')), matching: find.byIcon(Icons.edit)));
    await t.pumpAndSettle();
    expect(find.textContaining('كلمة مرور جديدة'), findsOneWidget);
    expect(find.byKey(const Key('ownerPasswordLocked')), findsNothing);
  });
}
