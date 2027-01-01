import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/parties.dart';
import 'package:almarwa_lite/theme.dart';

/// عميل عنده أكتر من خطة تقسيط: كل فاتورة بلوك لوحدها، والإجمالي فوق بيجمعهم كلهم.
void main() {
  http.Response js(Object o) =>
      http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json; charset=utf-8'});

  // ٣ خطط بأقساط متداخلة الشهور. الشهور محسوبة من «النهارده» مش من تاريخ ثابت،
  // وإلا التست يفشل كل ما الشهر يتغيّر (حصل مع بداية يناير ٢٠٢٧).
  final now = DateTime.now();
  DateTime mo(int offset, int day) => DateTime.utc(now.year, now.month + offset, day);
  String moDay(int offset, int day) { final x = mo(offset, day); return '${x.year.toString().padLeft(4, '0')}-${x.month.toString().padLeft(2, '0')}-${x.day.toString().padLeft(2, '0')}'; }
  // الفواتير اللي الشاشة هتقراها برقمها — تست بيغيّرها عشان يورّي فاتورة مش متطابقة
  final salesMock = <int, Map>{};

  final planA = {
    'id': 7, 'partyId': 1, 'saleNumber': 12, 'at': '2026-09-01T10:00:00.000Z', 'totalPiasters': 162498,
    'remainingPiasters': 81249, 'lateCount': 1,
    'installments': [
      for (var i = 1; i <= 6; i++)
        {'id': i, 'seq': i, 'amountPiasters': 27083,
         'dueAt': mo(i - 4, 1).toIso8601String(),
         'paidAt': i <= 3 ? mo(i - 4, 2).toIso8601String() : null,
         'late': i == 4},
    ],
  };
  final planB = {
    'id': 9, 'partyId': 1, 'saleNumber': 27, 'at': '2026-10-15T09:00:00.000Z', 'totalPiasters': 200000,
    'remainingPiasters': 100000, 'lateCount': 1,
    'installments': [
      for (var i = 1; i <= 4; i++)
        {'id': 20 + i, 'seq': i, 'amountPiasters': 50000,
         'dueAt': mo(i - 3, 15).toIso8601String(),
         'paidAt': i <= 2 ? mo(i - 3, 15).toIso8601String() : null,
         'late': i == 3},
    ],
  };
  final planC = {
    'id': 11, 'partyId': 1, 'saleNumber': 41, 'at': '2026-11-20T11:00:00.000Z', 'totalPiasters': 90000,
    'remainingPiasters': 90000, 'lateCount': 0,
    'installments': [
      for (var i = 1; i <= 3; i++)
        {'id': 40 + i, 'seq': i, 'amountPiasters': 30000,
         'dueAt': mo(i, 20).toIso8601String(), 'paidAt': null, 'late': false},
    ],
  };

  salesMock.addAll({
    12: {'number': 12, 'totalPiasters': 162498, 'discountPiasters': 0, 'lines': [
      {'qty': 2, 'unitPricePiasters': 45000, 'lineDiscountPiasters': 0, 'item': {'name': 'زيت عافية ١ لتر'}},
      {'qty': 1, 'unitPricePiasters': 50000, 'lineDiscountPiasters': 0, 'item': {'name': 'سكر ١ كجم'}},
      {'qty': 1, 'unitPricePiasters': 22498, 'lineDiscountPiasters': 0, 'item': {'name': 'شاي العروسة ٢٥٠ جم'}},
    ]},
    27: {'number': 27, 'totalPiasters': 200000, 'discountPiasters': 0, 'lines': [
      {'qty': 4, 'unitPricePiasters': 50000, 'lineDiscountPiasters': 0, 'item': {'name': 'أرز ٥ كجم'}},
    ]},
    // ٤١: صنف موزون (السعر بالكيلو والكمية بالجرام) + خصم فاتورة = إجمالي الفاتورة
    41: {'number': 41, 'totalPiasters': 90000, 'discountPiasters': 20000, 'lines': [
      {'qty': 1500, 'unitName': 'كجم', 'unitPricePiasters': 40000, 'lineDiscountPiasters': 0, 'item': {'name': 'لحمة بلدي', 'unitType': 'WEIGHT'}},
      {'qty': 1, 'unitPricePiasters': 50000, 'lineDiscountPiasters': 0, 'item': {'name': 'مكرونة ٤٠٠ جم'}},
    ]},
  });

  Future<void> pump(WidgetTester t, List<Map> plans) async {
    t.view.physicalSize = const Size(1366, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/parties') return js([{'id': 1, 'name': 'مروة عبد الرحيم على قاسم', 'kind': 'CUSTOMER', 'phone': '01005539595', 'purchasesPiasters': 452498}]);
      if (p == '/parties/balances') return js({'rows': [{'id': 1, 'name': 'مروة', 'kind': 'CUSTOMER', 'remainingPiasters': 271249}], 'receivablesPiasters': 241249, 'payablesPiasters': 0});
      if (p == '/installments/customers') return js({'rows': plans, 'lateCount': 3, 'latePiasters': 127083});
      if (p == '/installments') return js(plans);
      if (p.startsWith('/loyalty/phones')) return js([{'phone': '01005539595', 'totalPiasters': 452498}]);
      if (p.startsWith('/loyalty')) return js({'totalPiasters': 452498, 'missingPhone': false, 'tier': {'name': 'فضي'}, 'hasReset': false});
      if (p.startsWith('/purchases')) return js([]);
      if (p.startsWith('/sales/')) {
        final n = int.tryParse(p.split('/').last) ?? 0;
        return js(salesMock[n] ?? {});
      }
      if (p == '/parties/1') return js({'party': {'id': 1, 'name': 'مروة عبد الرحيم على قاسم', 'kind': 'CUSTOMER', 'phone': '01005539595'},
        'entries': [], 'sales': [], 'openingBalancePiasters': 0, 'closingBalancePiasters': 271249, 'ledger': [],
        'boughtPiasters': 452498, 'paidPiasters': 81249, 'remainingPiasters': 271249});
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

  testWidgets('٣ خطط: تاب لكل فاتورة، أقساط الفاتورة بس، والإجمالي ثابت في كل التابات', (t) async {
    await pump(t, [planA, planB, planC]);
    expect(find.byKey(const Key('instalmentsBlock')), findsOneWidget);

    // تاب لكل فاتورة، برقمها وحالتها
    for (var i = 0; i < 3; i++) {
      expect(find.byKey(Key('instTab-$i')), findsOneWidget);
    }
    expect(find.textContaining('00000012'), findsWidgets);
    expect(find.textContaining('00000027'), findsWidgets);
    expect(find.textContaining('00000041'), findsWidgets);
    // الحالة على التاب: فاتورة ١٢ و٢٧ فيهم متأخر، وفاتورة ٤١ جاي
    expect(find.text('فيه متأخر'), findsNWidgets(2));
    expect(find.text('جاي'), findsWidgets);

    // الافتراضي: أول خطة فيها متأخر = فاتورة ١٢ → أقساطها بس هي الظاهرة
    expect(find.byKey(const Key('instPlan-0')), findsOneWidget);
    expect(find.byKey(const Key('instPlan-1')), findsNothing);
    expect(find.byKey(const Key('instPlan-2')), findsNothing);
    expect(find.byKey(const Key('instRow-0-1')), findsOneWidget);
    expect(find.byKey(const Key('instRow-1-1')), findsNothing);
    expect(find.byKey(const Key('instRow-2-1')), findsNothing);

    // أصناف الفاتورة المختارة فوق جدول الأقساط: ٩٠٠ + ٥٠٠ + ٢٢٤.٩٨ = ١,٦٢٤.٩٨ = إجمالي الفاتورة
    expect(find.byKey(const Key('instItems-0')), findsOneWidget);
    expect(find.text('زيت عافية ١ لتر'), findsOneWidget);
    expect(find.text('سكر ١ كجم'), findsOneWidget);
    expect(find.text('شاي العروسة ٢٥٠ جم'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('instItemsTotal-0'))).data, contains('1,624.98'));
    expect(find.byKey(const Key('instItems-1')), findsNothing);

    // الإجمالي فوق = مجموع كل الخطط، مش الخطة المعروضة
    String total() => t.widget<Text>(find.byKey(const Key('instRemainingMoney'))).data!;
    String late() => t.widget<Text>(find.byKey(const Key('instLateCount'))).data!;
    String unpaidCount() => t.widget<Text>(find.byKey(const Key('instRemainingMonths'))).data!;
    expect(total(), contains('2,712.49'));
    expect(total(), contains('كل الخطط'));
    expect(late(), contains('2'));
    expect(unpaidCount(), contains('8'));
    expect(t.widget<Text>(find.byKey(const Key('instLastPaid'))).data, contains(moDay(-1, 15)));
    final before = [total(), late(), unpaidCount()];

    // تاب فاتورة ٢٧: أقساطها بس، والإجمالي زي ما هو
    await t.tap(find.byKey(const Key('instTab-1')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('instPlan-1')), findsOneWidget);
    expect(find.byKey(const Key('instPlan-0')), findsNothing);
    expect(find.byKey(const Key('instRow-1-1')), findsOneWidget);
    expect(find.byKey(const Key('instRow-0-1')), findsNothing);
    expect([total(), late(), unpaidCount()], before);
    expect(t.widget<Text>(find.byKey(const Key('instPlanRemaining-1'))).data, contains('1,000.00'));
    // وأصناف الفاتورة اللي في التاب ده بس
    expect(find.byKey(const Key('instItems-1')), findsOneWidget);
    expect(find.byKey(const Key('instItems-0')), findsNothing);
    expect(find.text('أرز ٥ كجم'), findsOneWidget);
    expect(find.text('زيت عافية ١ لتر'), findsNothing);
    expect(t.widget<Text>(find.byKey(const Key('instItemsTotal-1'))).data, contains('2,000.00'));

    // تاب فاتورة ٤١: جاي، مفيش مدفوع، والإجمالي لسه زي ما هو
    await t.tap(find.byKey(const Key('instTab-2')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('instPlan-2')), findsOneWidget);
    expect(find.byKey(const Key('instRow-2-1')), findsOneWidget);
    expect(find.byKey(const Key('instRow-1-1')), findsNothing);
    expect(t.widget<Text>(find.byKey(const Key('instPlanRemaining-2'))).data, contains('900.00'));
    expect([total(), late(), unpaidCount()], before);
    // أصناف ٤١: الموزون ١.٥ كجم × ٤٠٠ = ٦٠٠ (مش ٦٠,٠٠٠) + ٥٠٠ = ١,١٠٠، ناقص خصم فاتورة ٢٠٠ = ٩٠٠ = إجمالي الفاتورة
    expect(find.byKey(const Key('instItems-2')), findsOneWidget);
    expect(find.text('لحمة بلدي'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('instItemsTotal-2'))).data, contains('1,100.00'));
    expect(t.widget<Text>(find.byKey(const Key('instItemsDiscount-2'))).data, contains('200.00'));
    expect(t.widget<Text>(find.byKey(const Key('instItemsNet-2'))).data, contains('900.00'));
    expect(t.widget<Text>(find.byKey(const Key('instItemsNet-2'))).style?.color, Brand.ok);
  });

  testWidgets('فاتورة أصنافها مش مطابقة لإجماليها: الرقم بيتعلّم بالأحمر', (t) async {
    // تاب فاتورة ٢٧ بأصناف ناقصة عن إجماليها — الحالة دي لازم تبان، ما تتخبّاش
    salesMock[27] = {'number': 27, 'totalPiasters': 200000, 'discountPiasters': 0, 'lines': [
      {'qty': 2, 'unitPricePiasters': 50000, 'lineDiscountPiasters': 0, 'item': {'name': 'أرز ٥ كجم'}},
    ]};
    await pump(t, [planB]);
    expect(t.widget<Text>(find.byKey(const Key('instItemsTotal-0'))).data, contains('1,000.00'));
    expect(t.widget<Text>(find.byKey(const Key('instItemsTotal-0'))).style?.color, Brand.danger);
    salesMock[27] = {'number': 27, 'totalPiasters': 200000, 'discountPiasters': 0, 'lines': [
      {'qty': 4, 'unitPricePiasters': 50000, 'lineDiscountPiasters': 0, 'item': {'name': 'أرز ٥ كجم'}},
    ]};
  });

  testWidgets('خطة واحدة لسه زي الأول: القسط الشهري والمتبقي من التقسيط', (t) async {
    await pump(t, [planA]);
    expect(t.widget<Text>(find.byKey(const Key('instMonthly'))).data, contains('270.83'));
    expect(t.widget<Text>(find.byKey(const Key('instRemainingMoney'))).data, contains('812.49'));
    expect(find.byKey(const Key('instLateCount')), findsNothing);
    expect(find.byKey(const Key('instRow-1')), findsOneWidget);
    // خطة واحدة = مفيش تابات
    expect(find.byKey(const Key('instTab-0')), findsNothing);
  });
}
