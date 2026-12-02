import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/audit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response js(Object o, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  testWidgets('سجل العمليات shows the action, the user, the amount, and filters by action', (t) async {
    t.view.physicalSize = const Size(1000, 1000); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final requested = <String>[];
    Map<String, dynamic> row(int id, String action, String user, int? amount, String? ref) =>
      {'id': id, 'at': '2026-12-02T10:00:00.000Z', 'userId': 1, 'userName': user, 'action': action, 'ref': ref, 'detail': null, 'amountPiasters': amount};
    final api = Api('http://x', client: MockClient((req) async {
      requested.add(req.url.toString());
      if (req.url.path == '/users') return js([{'id': 1, 'fullName': 'صاحب المحل'}]);
      if (req.url.path == '/audit') {
        if (req.url.queryParameters['action'] == 'sale_void') return js([row(2, 'sale_void', 'صاحب المحل', 5000, '12')]);
        return js([row(1, 'drawer_out', 'صاحب المحل', 1000, null), row(2, 'sale_void', 'صاحب المحل', 5000, '12')]);
      }
      return js([]);
    }))..token = 't';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: AuditScreen(api: api))));
    await t.pumpAndSettle();
    expect(find.text('إلغاء فاتورة - فاتورة 12'), findsOneWidget);
    expect(find.text('سحب من الدرج'), findsOneWidget);
    expect(find.text('50.00'), findsOneWidget);
    // filter by action
    await t.tap(find.byKey(const Key('auditAction'))); await t.pumpAndSettle();
    await t.tap(find.text('إلغاء فاتورة').last); await t.pumpAndSettle();
    expect(find.text('سحب من الدرج'), findsNothing);
    expect(find.text('إلغاء فاتورة - فاتورة 12'), findsOneWidget);
    expect(requested.any((u) => u.contains('action=sale_void')), isTrue);
  });
}
