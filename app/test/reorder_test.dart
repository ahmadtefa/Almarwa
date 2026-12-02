import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/alerts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response js(Object o, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  testWidgets('the reorder list is grouped by usual supplier and copies one supplier\'s order as plain text', (t) async {
    t.view.physicalSize = const Size(1000, 1000); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    Map<String, dynamic> row(int id, String name, String? sup, int q) => {'id': id, 'item': {'id': id, 'name': name, 'unitType': 'PIECE', 'shelf': null}, 'stock': 1, 'minStock': 5, 'suggestedQty': q, 'supplierName': sup};
    final api = Api('http://x', client: MockClient((req) async {
      if (req.url.path == '/alerts') return js({'count': 3, 'rows': [row(1, 'فول', 'مورد أ', 9), row(2, 'عدس', 'مورد أ', 4), row(3, 'سكر', null, 7)]});
      return js([]);
    }))..token = 't';
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async { if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String; return null; });
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: AlertsScreen(api: api))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('group-مورد أ')), findsOneWidget);
    expect(find.byKey(const Key('group-من غير مورد')), findsOneWidget);
    await t.tap(find.byKey(const Key('copyOrder-مورد أ'))); await t.pumpAndSettle();
    expect(copied, 'طلب بضاعة من مورد أ:\n- فول: 9\n- عدس: 4');
    expect(copied, isNot(contains('سكر')));
  });
}
