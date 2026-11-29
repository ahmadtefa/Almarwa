import 'package:almarwa_lite/cart.dart';
import 'package:almarwa_lite/main.dart';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/money.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'dart:convert';

void main() {
  test('money format and parse use integer piasters', () {
    expect(fmtMoney(123456), '1,234.56');
    expect(parseMoney('12.5'), 1250);
    expect(parseMoney('١٢٫٥٠'), 1250);
    expect(parseMoney('abc'), isNull);
    expect(parseMoney('1.234'), isNull);
  });

  test('cart totals, merge same item, discount', () {
    final c = Cart()..add(1, 'شاي', 1000)..add(1, 'شاي', 1000)..add(2, 'سكر', 550);
    expect(c.lines.length, 2);
    expect(c.subtotal, 2550);
    c.discountPiasters = 50;
    expect(c.total, 2500);
    c.setQty(2, 0);
    expect(c.lines.length, 1);
  });

  testWidgets('login shows server fix-it message, then forced password change, then shell', (t) async {
    var changed = false;
    final client = MockClient((req) async {
      Map<String, dynamic> j(Object o) => o as Map<String, dynamic>;
      if (req.url.path == '/auth/login') {
        final b = j(jsonDecode(req.body));
        if (b['password'] != 'admin1234') {
          return http.Response.bytes(utf8.encode(jsonEncode({'message': 'اسم المستخدم أو كلمة المرور غير صحيحة. راجع الكتابة.'})), 401, headers: {'content-type': 'application/json; charset=utf-8'});
        }
        return http.Response.bytes(utf8.encode(jsonEncode({'token': 't', 'role': 'OWNER', 'name': 'صاحب المحل', 'mustChangePassword': !changed})), 201);
      }
      if (req.url.path == '/auth/change-password') { changed = true; return http.Response('{"ok":true}', 201); }
      return http.Response('[]', 200);
    });
    await t.pumpWidget(AlmarwaApp(api: Api('http://x', client: client)));
    await t.enterText(find.byKey(const Key('user')), 'admin');
    await t.enterText(find.byKey(const Key('pass')), 'wrong');
    await t.tap(find.byKey(const Key('loginBtn')));
    await t.pumpAndSettle();
    expect(find.textContaining('راجع الكتابة'), findsOneWidget);
    await t.enterText(find.byKey(const Key('pass')), 'admin1234');
    await t.tap(find.byKey(const Key('loginBtn')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('newpass')), findsOneWidget);
    await t.enterText(find.byKey(const Key('newpass')), 'newpass123');
    await t.tap(find.byKey(const Key('changeBtn')));
    await t.pumpAndSettle();
    expect(find.text('الكاشير'), findsWidgets);
    expect(find.byKey(const Key('scan')), findsOneWidget);
  });
}
