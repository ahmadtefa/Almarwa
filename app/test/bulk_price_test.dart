import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/price_bulk.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response js(Object o, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  Future<void> open(WidgetTester t, MockClient c, {List<String> perms = const ['sell', 'items_edit']}) async {
    t.view.physicalSize = const Size(1000, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final api = Api('http://x', client: c)..token = 't'..perms = perms;
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: Builder(builder: (ctx) => TextButton(onPressed: () => showBulkPrice(ctx, api, [1, 2]), child: const Text('go'))))));
    await t.tap(find.text('go')); await t.pumpAndSettle();
  }

  testWidgets('preview first, then confirm; the amount goes as piasters and nothing is saved before confirm', (t) async {
    final posts = <Map<String, dynamic>>[];
    await open(t, MockClient((req) async {
      final b = jsonDecode(req.body) as Map<String, dynamic>; posts.add(b);
      final rows = [{'id': 1, 'name': 'شاي', 'oldPiasters': 8500, 'newPiasters': 9350, 'changed': true}];
      return js({'preview': b['preview'], 'count': 1, 'unitsNotChanged': 0, 'rows': rows});
    }));
    await t.enterText(find.byKey(const Key('bulkValue')), '10');
    await t.tap(find.byKey(const Key('bulkPreview'))); await t.pumpAndSettle();
    expect(find.textContaining('93.50'), findsOneWidget);
    expect(posts.single['preview'], true); expect(posts.single['mode'], 'PCT'); expect(posts.single['value'], 10);
    await t.tap(find.byKey(const Key('bulkApply'))); await t.pumpAndSettle();
    expect(posts.last['preview'], false);
    expect(posts.length, 2);
  });

  testWidgets('a bad number is refused with the fix; margin mode is offered only with the cost permission', (t) async {
    final posts = <String>[];
    await open(t, MockClient((req) async { posts.add(req.body); return js({}); }));
    await t.enterText(find.byKey(const Key('bulkValue')), 'abc');
    await t.tap(find.byKey(const Key('bulkPreview'))); await t.pumpAndSettle();
    expect(find.textContaining('اكتب النسبة بالأرقام'), findsOneWidget);
    expect(posts, isEmpty);
    await t.tap(find.byKey(const Key('bulkMode'))); await t.pumpAndSettle();
    expect(find.text('حسب هامش ربح %'), findsNothing);
  });
}
