import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/expenses.dart';
import 'package:almarwa_lite/screens/purchases.dart';

/// تاريخ المعاملة = النهارده من غير ما المستخدم يكتبه.
http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});
String _today() {
  final n = DateTime.now();
  return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
}

void main() {
  testWidgets('مصروف جديد: التاريخ مفتوح على النهارده', (t) async {
    final api = Api('http://x', client: MockClient((r) async {
      if (r.url.path == '/expenses/categories') return _j([{'id': 1, 'name': 'نقل'}]);
      if (r.url.path == '/expenses') return _j({'rows': [], 'totalPiasters': 0, 'byCategory': [], 'byMonth': []});
      return _j([]);
    }))..token = 't'..role = 'OWNER'..perms = const ['reports'];
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('ar')], home: Scaffold(body: ExpensesScreen(api: api))));
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.add).first);
    await t.pumpAndSettle();
    expect(find.text('التاريخ: ${_today()}'), findsOneWidget);
  });

  testWidgets('فاتورة شراء: تاريخ الاستحقاق بيتفتح على النهارده لما المستخدم يفتحه', (t) async {
    final api = Api('http://x', client: MockClient((r) async {
      if (r.url.path == '/items') return _j([]);
      if (r.url.path == '/parties') return _j([]);
      if (r.url.path == '/purchases') return _j([]);
      return _j([]);
    }))..token = 't'..role = 'OWNER'..perms = const ['purchase', 'items_edit'];
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('ar')], home: Scaffold(body: PurchasesScreen(api: api))));
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.add).first);
    await t.pumpAndSettle();
    // تقويم تاريخ الاستحقاق بيفتح على النهارده
    await t.tap(find.byKey(const Key('pDueDate')));
    await t.pumpAndSettle();
    final dialog = t.widget<DatePickerDialog>(find.byType(DatePickerDialog));
    expect(dialog.initialDate, isNotNull);
    final d = dialog.initialDate!;
    expect('${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}', _today());
  });
}
