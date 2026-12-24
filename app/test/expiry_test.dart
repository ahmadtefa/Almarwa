import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/reports.dart';
import 'package:almarwa_lite/screens/stock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  test('جدول «قربت تنتهي»: الأعمدة والحالة وحصر الفترات', () {
    final t = tableFor('expiry', {'rows': [
      {'name': 'لبن', 'qty': 3, 'expiry': '2026-11-01T00:00:00.000Z', 'daysLeft': -4, 'unitType': 'PIECE'},
      {'name': 'جبنة', 'qty': 5, 'expiry': '2026-12-05T00:00:00.000Z', 'daysLeft': 3, 'unitType': 'PIECE'},
      {'name': 'زبادي', 'qty': 8, 'expiry': '2026-12-12T00:00:00.000Z', 'daysLeft': 10, 'unitType': 'PIECE'},
      {'name': 'عصير', 'qty': 2, 'expiry': '2026-12-28T00:00:00.000Z', 'daysLeft': 26, 'unitType': 'PIECE'},
    ]});
    expect(t.title, contains('قربت تنتهي'));
    expect(t.rows[0][3], 'انتهى منذ 4 يوم');
    // تاريخ الانتهاء بيترندر باليوم المحلي مش يوم UTC
    expect(t.rows[1][2], '2026-12-05');
    expect(t.rows[1][3], 'باقي 3 يوم');
    expect(t.notes.first, contains('منتهي: 1'));
    expect(t.notes.first, contains('7 أيام أو أقل: 1'));
    expect(t.notes.first, contains('8-15 يوم: 1'));
    expect(t.notes.first, contains('16-30 يوم: 1'));
  });

  testWidgets('استلام صنف «له تاريخ صلاحية»: خانة التاريخ ظاهرة ومطلوبة، وبتتبعت مع الاستلام', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    Map<String, dynamic>? received;
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/items') return _json([
        {'id': 1, 'name': 'لبن جهينة', 'pricePiasters': 2500, 'unitType': 'PIECE', 'stock': 0, 'hasExpiry': true},
        {'id': 2, 'name': 'صابون', 'pricePiasters': 1500, 'unitType': 'PIECE', 'stock': 3},
      ]);
      if (p == '/stock/low') return _json([]);
      if (p == '/stock/receive' && req.method == 'POST') { received = jsonDecode(req.body) as Map<String, dynamic>; return _json({'ok': true}, 201); }
      return _json({});
    });
    final api = Api('http://x', client: client)..token = 't'..perms = ['stock_receive', 'cost'];
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates, home: Scaffold(body: StockScreen(api: api))));
    for (var i = 0; i < 10; i++) { await t.pump(const Duration(milliseconds: 100)); }
    final receiveBtn = find.byKey(const Key('receive-1'));
    expect(receiveBtn, findsOneWidget);
    await t.tap(receiveBtn);
    for (var i = 0; i < 10; i++) { await t.pump(const Duration(milliseconds: 100)); }
    expect(find.byKey(const Key('receiveExpiry')), findsOneWidget);
    // من غير التاريخ: رسالة تقول إيه الناقص (والحوار بيقفل زي باقي أخطاء الاستلام)
    await t.enterText(find.byKey(const Key('receiveQty')), '10');
    await t.tap(find.byKey(const Key('receiveSave')));
    for (var i = 0; i < 10; i++) { await t.pump(const Duration(milliseconds: 100)); }
    expect(find.textContaining('تاريخ صلاحية'), findsWidgets);
    expect(received, isNull);
    // نفتح تاني ونكمّل بالتاريخ: بيتبعت
    await t.tap(find.byKey(const Key('receive-1')));
    for (var i = 0; i < 10; i++) { await t.pump(const Duration(milliseconds: 100)); }
    await t.enterText(find.byKey(const Key('receiveQty')), '10');
    // تاريخ الصلاحية بيتختار من التقويم (مش كتابة): بنفتحه ونختار يوم ١٥ في الشهر اللي فاتح عليه
    final start = DateTime.now().add(const Duration(days: 180));
    final expected = '${start.year}-${start.month.toString().padLeft(2, '0')}-15';
    await t.tap(find.byKey(const Key('receiveExpiry')));
    await t.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await t.tap(find.text('15').last);
    await t.pumpAndSettle();
    await t.tap(find.descendant(of: find.byType(DatePickerDialog), matching: find.byType(TextButton)).last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('receiveSave')));
    for (var i = 0; i < 10; i++) { await t.pump(const Duration(milliseconds: 100)); }
    expect(received, isNotNull);
    expect(received!['expiryDate'], expected);
    expect(received!['qty'], 10);
  });
}
