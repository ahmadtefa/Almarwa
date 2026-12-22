import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/parties.dart';

/// تفصيل الأقساط في كشف العميل: سطر لكل قسط + ملخص فوقه.
void main() {
  http.Response js(Object o, [int code = 200]) =>
      http.Response(jsonEncode(o), code, headers: {'content-type': 'application/json; charset=utf-8'});

  final plan = {
    'id': 7, 'partyId': 1, 'name': 'مروة عبد الرحيم على قاسم',
    'remainingPiasters': 108332, 'lateCount': 1, 'nextDueAt': '2026-12-01T00:00:00.000Z', 'nextPiasters': 27083,
    'installments': [
      {'id': 1, 'seq': 1, 'dueAt': '2026-09-01T00:00:00.000Z', 'amountPiasters': 27083, 'paidAt': '2026-09-02T10:00:00.000Z', 'late': false},
      {'id': 2, 'seq': 2, 'dueAt': '2026-10-01T00:00:00.000Z', 'amountPiasters': 27083, 'paidAt': '2026-10-03T09:00:00.000Z', 'late': false},
      {'id': 3, 'seq': 3, 'dueAt': '2026-11-01T00:00:00.000Z', 'amountPiasters': 27083, 'paidAt': '2026-11-01T12:00:00.000Z', 'late': false},
      {'id': 4, 'seq': 4, 'dueAt': '2026-12-01T00:00:00.000Z', 'amountPiasters': 27083, 'paidAt': null, 'late': true},
      {'id': 5, 'seq': 5, 'dueAt': '2027-01-01T00:00:00.000Z', 'amountPiasters': 27083, 'paidAt': null, 'late': false},
      {'id': 6, 'seq': 6, 'dueAt': '2027-02-01T00:00:00.000Z', 'amountPiasters': 27083, 'paidAt': null, 'late': false},
    ],
  };

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1366, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/parties') return js([{'id': 1, 'name': 'مروة عبد الرحيم على قاسم', 'kind': 'CUSTOMER', 'phone': '01005539595', 'purchasesPiasters': 1625000}]);
      if (p == '/parties/balances') return js({'rows': [{'id': 1, 'name': 'مروة عبد الرحيم على قاسم', 'kind': 'CUSTOMER', 'remainingPiasters': 108332}], 'receivablesPiasters': 108332, 'payablesPiasters': 0});
      if (p == '/installments/customers') return js({'rows': [plan], 'lateCount': 1, 'latePiasters': 27083});
      if (p == '/installments') return js([plan]);
      if (p.startsWith('/loyalty/phones')) return js([{'phone': '01005539595', 'totalPiasters': 1625000, 'tier': null, 'hasReset': false}]);
      if (p.startsWith('/loyalty')) return js({'totalPiasters': 1625000, 'missingPhone': false, 'tier': {'name': 'فضي'}, 'nextTier': null, 'toNextPiasters': 0, 'hasReset': false});
      if (p == '/parties/1') return js({'party': {'id': 1, 'name': 'مروة عبد الرحيم على قاسم', 'kind': 'CUSTOMER', 'phone': '01005539595'},
        'entries': [], 'sales': [], 'boughtPiasters': 1625000, 'paidPiasters': 0, 'remainingPiasters': 108332});
      return js([]);
    }))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: PartiesScreen(api: api)),
    ));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('party-1')));
    await t.pumpAndSettle();
  }

  testWidgets('كل قسط بسطر: المبلغ والاستحقاق والسداد والحالة + ملخص فوقهم', (t) async {
    await pump(t);
    expect(find.byKey(const Key('instalmentsBlock')), findsOneWidget);
    // الملخص
    expect(find.byKey(const Key('instMonthly')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('instMonthly'))).data, contains('270.83'));
    expect(t.widget<Text>(find.byKey(const Key('instLastPaid'))).data, contains('2026-11-01'));
    expect(t.widget<Text>(find.byKey(const Key('instRemainingMonths'))).data, contains('3'));
    expect(t.widget<Text>(find.byKey(const Key('instRemainingMoney'))).data, contains('812.49'));
    // الحساب كله 1,083.32 ≠ خطة التقسيط 812.49 → بيظهر سطر يوضّح الفرق
    expect(find.byKey(const Key('instAccountRemaining')), findsOneWidget);
    // السطور الستة
    for (var i = 1; i <= 6; i++) {
      expect(find.byKey(Key('instRow-$i')), findsOneWidget);
    }
    // الحالات: ٣ مدفوع، ١ متأخر، ٢ مستحق (تسمية أحمد: مدفوع/مستحق/متأخر)
    expect(find.text('مدفوع'), findsNWidgets(3));
    expect(find.text('متأخر'), findsWidgets);
    expect(find.text('مستحق'), findsNWidgets(2));
    // تاريخ السداد بيظهر لللي اتدفع، و«—» لللي لسه
    expect(find.text('2026-09-02'), findsOneWidget);
    expect(find.text('—'), findsNWidgets(3));
  });
}
