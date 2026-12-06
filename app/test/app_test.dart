import 'package:almarwa_lite/cart.dart';
import 'package:almarwa_lite/main.dart';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/money.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  licenseTests();
  setUp(() => SharedPreferences.setMockInitialValues({'serverUrl': 'http://shop-pc:3100'}));
  test('money format and parse use integer piasters', () {
    expect(fmtMoney(123456), '1,234.56');
    expect(parseMoney('12.5'), 1250);
    expect(parseMoney('١٢٫٥٠'), 1250);
    expect(parseMoney('abc'), isNull);
    expect(parseMoney('1.234'), isNull);
  });

  test('weight: grams parsing, qty text, line amount match the server', () {
    expect(parseGrams('0.25'), 250);
    expect(parseGrams('١٫٥'), 1500);
    expect(parseGrams('0'), isNull);
    expect(parseGrams('1.2345'), isNull);
    expect(fmtQty(true, 250), '0.25');
    expect(fmtQty(true, 1500), '1.5');
    expect(fmtQty(false, 3), '3');
    expect(lineAmount(true, 20000, 250), 5000);
    final c = Cart()..add(9, 'جبنة', 20000, isWeight: true, qty: 250)..add(9, 'جبنة', 20000, isWeight: true, qty: 250);
    expect(c.lines.single.qty, 500);
    expect(c.subtotal, 10000);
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
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('gear')));
    await t.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'http://shop-pc:3100'), findsOneWidget); // saved address restored
    await t.tap(find.text('إلغاء'));
    await t.pumpAndSettle();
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
    await t.enterText(find.byKey(const Key('newpass2')), 'newpass124');
    await t.tap(find.byKey(const Key('changeBtn')));
    await t.pumpAndSettle();
    expect(find.textContaining('مش زي بعض'), findsOneWidget); // mismatch: nothing sent, clear fix
    expect(changed, false);
    // eye toggle shows what was typed
    expect(t.widget<TextField>(find.descendant(of: find.byKey(const Key('newpass')), matching: find.byType(TextField))).obscureText, true);
    await t.tap(find.byKey(const Key('newpassEye')));
    await t.pump();
    expect(t.widget<TextField>(find.descendant(of: find.byKey(const Key('newpass')), matching: find.byType(TextField))).obscureText, false);
    await t.enterText(find.byKey(const Key('newpass2')), 'newpass123');
    await t.tap(find.byKey(const Key('changeBtn')));
    await t.pumpAndSettle();
    expect(find.text('البيع'), findsWidgets);
    // the program opens on the home page: one tap takes the till
    expect(find.byKey(const Key('newSaleBig')), findsOneWidget);
    await t.tap(find.byKey(const Key('nav-البيع')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('scan')), findsOneWidget);
  });
}

void licenseTests() {
  testWidgets('expired licence: the shop opens with a red bar, and activation is one click away', (t) async {
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      if (req.url.path == '/auth/login') {
        return http.Response.bytes(utf8.encode(jsonEncode({'token': 't', 'role': 'OWNER', 'name': 'صاحب المحل', 'mustChangePassword': false})), 201);
      }
      if (req.url.path == '/license' && req.method == 'GET') {
        return http.Response.bytes(utf8.encode(jsonEncode({'mode': 'expired', 'daysLeft': 0, 'seats': 2, 'machineId': 'KM-AAAA-BBBB-CCCC-DDDD'})), 200);
      }
      if (req.url.path == '/license/request') return http.Response('{"requestCode":"ALMREQ1.abc.def"}', 200);
      return http.Response('[]', 200);
    });
    await t.pumpWidget(AlmarwaApp(api: Api('http://x', client: client)));
    await t.enterText(find.byKey(const Key('user')), 'admin');
    await t.enterText(find.byKey(const Key('pass')), 'whatever1');
    await t.tap(find.byKey(const Key('loginBtn')));
    await t.pumpAndSettle();
    // the owner reads his shop first: the bar says the trial ended, the data still opens
    expect(find.byKey(const Key('licBanner')), findsOneWidget);
    expect(find.textContaining('انتهت التجربة'), findsOneWidget);
    await t.tap(find.byKey(const Key('licActivate')));
    await t.pumpAndSettle();
    expect(find.text('انتهت فترة التجربة أو الترخيص'), findsOneWidget);
    expect(find.text('KM-AAAA-BBBB-CCCC-DDDD'), findsOneWidget);
    expect(find.byKey(const Key('actBtn')), findsOneWidget);
    expect(find.text('ALMREQ1.abc.def'), findsOneWidget);
  });

  testWidgets('first run finds the local server on 3103 when 3100-3102 were busy', (t) async {
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      if (req.url.port == 3103 && req.url.path == '/ping') return http.Response('{"app":"almarwa"}', 200);
      if (req.url.path == '/ping') return http.Response('{"app":"other"}', 200); // another program answering
      return http.Response('[]', 200);
    });
    await t.pumpWidget(AlmarwaApp(api: Api('http://localhost:3100', client: client)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('gear')));
    await t.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'http://localhost:3103'), findsOneWidget);
  });

  test('cart key: same content same key (retry returns the saved sale), changed content new key', () {
    final c = Cart()..add(1, 'شاي', 1000);
    final k = c.clientKey;
    expect(c.clientKey, k);
    c.add(1, 'شاي', 1000);
    expect(c.clientKey, isNot(k));
    expect(Cart().clientKey, isNot(Cart().clientKey));
    expect(c.refreshPrices({1: 1200}), ['شاي']);
    expect(c.total, 2400);
  });

  testWidgets('server not up yet on this PC: login explains the first start takes about a minute', (t) async {
    SharedPreferences.setMockInitialValues({'serverUrl': 'http://localhost:3100'});
    final client = MockClient((req) async => throw Exception('refused'));
    await t.pumpWidget(AlmarwaApp(api: Api('http://localhost:3100', client: client)));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('user')), 'admin');
    await t.enterText(find.byKey(const Key('pass')), 'x');
    await t.tap(find.byKey(const Key('loginBtn')));
    await t.pumpAndSettle();
    expect(find.textContaining('حوالي دقيقة'), findsOneWidget);
  });
}
