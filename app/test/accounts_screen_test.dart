import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/accounts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _js(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

/// الخزنة والبنك: قايمة حسابات بأرصدتها، حركة بإيد، تحويل، وكشف لكل حساب.
void main() {
  late List<Map> accounts;
  late List<Map> moves;
  late List<String> posts;
  late int nextId;

  setUp(() {
    nextId = 3;
    posts = [];
    moves = [];
    accounts = [
      {'id': 1, 'type': 'SAFE', 'typeName': 'خزنة', 'name': 'الخزنة', 'balancePiasters': 50000, 'inPiasters': 50000, 'outPiasters': 0},
      {'id': 2, 'type': 'BANK', 'typeName': 'حساب بنكي', 'name': 'بنك مصر', 'balancePiasters': 0, 'inPiasters': 0, 'outPiasters': 0},
    ];
  });

  Future<void> pump(WidgetTester t, {bool linked = false}) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/accounts' && r.method == 'GET') return _js({'accounts': accounts});
      if (p == '/accounts' && r.method == 'POST') {
        posts.add('ADD');
        final body = jsonDecode(r.body) as Map;
        accounts = [...accounts, {'id': nextId++, 'type': body['type'], 'typeName': body['type'] == 'BANK' ? 'حساب بنكي' : 'خزنة', 'name': body['name'], 'balancePiasters': 0, 'inPiasters': 0, 'outPiasters': 0}];
        return _js({'id': nextId - 1});
      }
      if (p == '/accounts/transfer') {
        final body = jsonDecode(r.body) as Map;
        posts.add('TRANSFER ${body['amountPiasters']}');
        return _js({'id': 1});
      }
      if (p.startsWith('/accounts/') && p.endsWith('/move')) {
        final body = jsonDecode(r.body) as Map;
        posts.add('MOVE ${body['direction']} ${body['amountPiasters']}');
        return _js({'id': 99});
      }
      if (p.startsWith('/accounts/') && p.endsWith('/moves')) {
        return _js({'id': 1, 'name': 'الخزنة', 'type': 'SAFE', 'typeName': 'خزنة', 'balancePiasters': 50000,
          'inPiasters': 50000, 'outPiasters': 0, 'moves': moves});
      }
      return _js([]);
    }))..token = 't'..perms = ['reports'];
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: AccountsScreen(api: api, linked: linked)),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('الحسابات بأرصدتها، وإيداع بإيد بيروح للسيرفر بالسبب', (t) async {
    await pump(t);
    expect(find.byKey(const Key('acc-1')), findsOneWidget);
    expect(find.byKey(const Key('acc-2')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('accBalance-1'))).data, contains('500.00'));

    await t.tap(find.byKey(const Key('accIn-1')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('accAmount')), '250.50');
    await t.enterText(find.byKey(const Key('accReason')), 'رصيد افتتاحي');
    await t.tap(find.byKey(const Key('accMoveOk')));
    await t.pumpAndSettle();
    expect(posts, contains('MOVE IN 25050'));
  });

  testWidgets('التحويل من حساب لحساب: المبلغ والسبب والتاريخ بيروحوا في مستند واحد', (t) async {
    await pump(t);
    await t.tap(find.byKey(const Key('accTransfer-1')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('accAmount')), '100');
    await t.enterText(find.byKey(const Key('accReason')), 'توريد للبنك');
    await t.tap(find.byKey(const Key('accTransferOk')));
    await t.pumpAndSettle();
    expect(posts, contains('TRANSFER 10000'));
  });

  testWidgets('حساب جديد: النوع والاسم', (t) async {
    await pump(t);
    await t.tap(find.byKey(const Key('accAdd')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('accName')), 'خزنة الفرع');
    await t.tap(find.byKey(const Key('accAddOk')));
    await t.pumpAndSettle();
    expect(posts, contains('ADD'));
    expect(find.text('خزنة الفرع'), findsOneWidget);
  });

  testWidgets('الكشف بيعرض الحركات بسببها ومصدرها', (t) async {
    moves = [
      {'id': 5, 'kind': 'IN', 'amountPiasters': 50000, 'reason': 'رصيد افتتاحي', 'at': '2026-12-25T09:00:00.000Z', 'refType': 'MANUAL'},
      {'id': 6, 'kind': 'OUT', 'amountPiasters': 12000, 'reason': 'فاتورة شراء 00000012', 'at': '2026-12-25T10:00:00.000Z', 'refType': 'PURCHASE'},
    ];
    await pump(t);
    await t.tap(find.byKey(const Key('accStatement-1')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('accStatement')), findsOneWidget);
    expect(find.textContaining('رصيد افتتاحي'), findsWidgets);
    expect(find.textContaining('فاتورة شراء'), findsWidgets);
  });

  testWidgets('متقترن بالمروه: الشاشة بتقول الحسابات هناك، ومفيش أي زرار حركة', (t) async {
    await pump(t, linked: true);
    expect(find.byKey(const Key('accLinked')), findsOneWidget);
    expect(find.text('الحسابات في المروه'), findsOneWidget);
    expect(find.byKey(const Key('accAdd')), findsNothing);
    expect(find.byKey(const Key('acc-1')), findsNothing);
  });
}
