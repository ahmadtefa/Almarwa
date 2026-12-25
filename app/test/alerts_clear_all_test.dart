import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/alerts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _js(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

/// «مسح الكل» في التنبيهات: بضغطة واحدة القايمة تفضى والجرس يرجع صفر، والجديد بس هو اللي يظهر.
void main() {
  late int clearCalls;
  late List<Map> openRows;

  setUp(() {
    clearCalls = 0;
    openRows = [
      {'id': 5, 'kind': 'OUT', 'item': {'id': 3, 'name': 'شاي العروسة', 'unitType': 'PIECE'}, 'stock': 0, 'minStock': 2, 'suggestedQty': 4, 'createdAt': '2026-12-20T10:00:00.000Z'},
      {'id': 6, 'kind': 'LOW', 'item': {'id': 4, 'name': 'سكر ناعم', 'unitType': 'PIECE'}, 'stock': 1, 'minStock': 5, 'suggestedQty': 9, 'createdAt': '2026-12-21T10:00:00.000Z'},
      {'id': 9, 'kind': 'INSTALLMENT', 'item': null, 'partyName': 'مروة', 'amountPiasters': 50000, 'dueAt': '2026-11-01T00:00:00.000Z', 'seq': 2},
    ];
  });

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/alerts' && r.method == 'GET') {
        return _js({'count': openRows.length, 'counts': {'out': 1, 'low': 1, 'installment': 1}, 'rows': openRows});
      }
      if (p == '/alerts/clear' && r.method == 'POST') {
        clearCalls++;
        final n = openRows.length;
        openRows = []; // السيرفر بيحفظ المفاتيح، فالقايمة بترجع فاضية من بعده
        return _js({'cleared': n});
      }
      if (p == '/alerts/history') return _js([]);
      if (p == '/loyalty/events') return _js([]);
      return _js([]);
    }))..token = 't'..perms = ['purchase'];
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: AlertsScreen(api: api)),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('زرار «مسح الكل» بيمسح بضغطة واحدة، والقايمة والعدد بيرجعوا صفر', (t) async {
    await pump(t);
    // قبل المسح: التنبيهات موجودة والعدد بيقولها
    expect(find.byKey(const Key('out-3')), findsOneWidget);
    expect(find.byKey(const Key('installment-9')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('alertsCounts'))).data, contains('نواقص 1'));

    await t.tap(find.byKey(const Key('alertsClearAll')));
    await t.pumpAndSettle();

    expect(clearCalls, 1); // ضغطة واحدة = نداء واحد، مفيش تأكيد في النص
    expect(find.byKey(const Key('out-3')), findsNothing);
    expect(find.byKey(const Key('installment-9')), findsNothing);
    expect(find.byKey(const Key('emptyAlerts')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('alertsCounts'))).data, contains('نواقص 0'));
  });

  testWidgets('مفيش تنبيهات: الزرار مقفول، مفيش نداء فاضي للسيرفر', (t) async {
    openRows = [];
    await pump(t);
    final btn = t.widget<TextButton>(find.byKey(const Key('alertsClearAll')));
    expect(btn.onPressed, isNull);
    expect(clearCalls, 0);
  });
}
