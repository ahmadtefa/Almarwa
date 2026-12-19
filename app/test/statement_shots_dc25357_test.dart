// Renders the two statement screenshots of the delivered build (dc25357):
// a customer with three installment plans, and a supplier.
// Run: SHOT_DIR=/tmp/shots-dc flutter test test/statement_shots_dc25357_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/parties.dart';
import 'package:almarwa_lite/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200,
    headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  final dir = Platform.environment['SHOT_DIR'];

  final planA = {
    'id': 7, 'partyId': 1, 'saleNumber': 12, 'at': '2026-09-01T10:00:00.000Z', 'totalPiasters': 162498,
    'remainingPiasters': 81249, 'lateCount': 1,
    'installments': [
      for (var i = 1; i <= 6; i++)
        {'id': i, 'seq': i, 'amountPiasters': 27083,
         'dueAt': DateTime.utc(2026, 8 + i, 1).toIso8601String(),
         'paidAt': i <= 3 ? DateTime.utc(2026, 8 + i, 2).toIso8601String() : null,
         'late': i == 4},
    ],
  };
  final planB = {
    'id': 9, 'partyId': 1, 'saleNumber': 27, 'at': '2026-10-15T09:00:00.000Z', 'totalPiasters': 200000,
    'remainingPiasters': 100000, 'lateCount': 1,
    'installments': [
      for (var i = 1; i <= 4; i++)
        {'id': 20 + i, 'seq': i, 'amountPiasters': 50000,
         'dueAt': DateTime.utc(2026, 9 + i, 15).toIso8601String(),
         'paidAt': i <= 2 ? DateTime.utc(2026, 9 + i, 15).toIso8601String() : null,
         'late': i == 3},
    ],
  };
  final planC = {
    'id': 11, 'partyId': 1, 'saleNumber': 41, 'at': '2026-11-20T11:00:00.000Z', 'totalPiasters': 90000,
    'remainingPiasters': 90000, 'lateCount': 0,
    'installments': [
      for (var i = 1; i <= 3; i++)
        {'id': 40 + i, 'seq': i, 'amountPiasters': 30000,
         'dueAt': DateTime.utc(2026, 12 + i, 20).toIso8601String(), 'paidAt': null, 'late': false},
    ],
  };

  Future<void> loadFonts() async {
    // The shop's own family: the theme asks for IBMPlexSansArabic, and a font
    // loaded under another name leaves every word as a box.
    final reg = ByteData.view(File('assets/fonts/IBMPlexSansArabic-Regular.ttf').readAsBytesSync().buffer);
    final med = ByteData.view(File('assets/fonts/IBMPlexSansArabic-Medium.ttf').readAsBytesSync().buffer);
    final semi = ByteData.view(File('assets/fonts/IBMPlexSansArabic-SemiBold.ttf').readAsBytesSync().buffer);
    final bold = ByteData.view(File('assets/fonts/IBMPlexSansArabic-Bold.ttf').readAsBytesSync().buffer);
    await (FontLoader('IBMPlexSansArabic')
      ..addFont(Future.value(reg))
      ..addFont(Future.value(med))
      ..addFont(Future.value(semi))
      ..addFont(Future.value(bold))).load();
    await (FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.view(File('/tmp/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync().buffer)))).load();
  }

  Future<void> capture(WidgetTester t, String path) async {
    final view = t.binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    final image = await layer.toImage(Offset.zero & view.size);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(path).writeAsBytesSync(data!.buffer.asUint8List());
  }

  Future<void> pumpStatement(WidgetTester t, {required bool supplier}) async {
    t.view.physicalSize = const Size(1366, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final kind = supplier ? 'SUPPLIER' : 'CUSTOMER';
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/parties') {
        return _j([
          {'id': 1, 'name': supplier ? 'مورد المراعي 38' : 'مروة عبد الرحيم على قاسم', 'kind': kind,
           'phone': supplier ? '01111000038' : '01005539595',
           'purchasesPiasters': supplier ? 17153773 : 452498}
        ]);
      }
      if (p == '/parties/balances') {
        return _j({'rows': [{'id': 1, 'name': 'x', 'kind': kind, 'remainingPiasters': supplier ? 5880775 : 271249}],
          'receivablesPiasters': supplier ? 0 : 241249, 'payablesPiasters': supplier ? 5880775 : 0});
      }
      if (p == '/installments/customers') return _j({'rows': [planA, planB, planC], 'lateCount': 3, 'latePiasters': 127083});
      if (p == '/installments') return _j(supplier ? [] : [planA, planB, planC]);
      if (p.startsWith('/loyalty')) return _j({'totalPiasters': 0, 'missingPhone': false, 'hasReset': false});
      if (p.startsWith('/purchases')) return _j([]);
      // فاتورة كل خطة برقمها: أصنافها (وفيهم صنف موزون) وخصم فاتورتها لو فيه
      if (p.startsWith('/sales/')) {
        final n = int.tryParse(p.split('/').last) ?? 0;
        if (n == 12) return _j({'number': 12, 'totalPiasters': 162498, 'discountPiasters': 0, 'lines': [
          {'qty': 2, 'unitPricePiasters': 45000, 'lineDiscountPiasters': 0, 'item': {'name': 'زيت عافية ١ لتر'}},
          {'qty': 1, 'unitPricePiasters': 50000, 'lineDiscountPiasters': 0, 'item': {'name': 'سكر ١ كجم'}},
          {'qty': 1, 'unitPricePiasters': 22498, 'lineDiscountPiasters': 0, 'item': {'name': 'شاي العروسة ٢٥٠ جم'}},
        ]});
        if (n == 27) return _j({'number': 27, 'totalPiasters': 200000, 'discountPiasters': 0, 'lines': [
          {'qty': 4, 'unitPricePiasters': 50000, 'lineDiscountPiasters': 0, 'item': {'name': 'أرز ٥ كجم'}},
        ]});
        return _j({'number': n, 'totalPiasters': 90000, 'discountPiasters': 20000, 'lines': [
          {'qty': 1500, 'unitName': 'كجم', 'unitPricePiasters': 40000, 'lineDiscountPiasters': 0,
           'item': {'name': 'لحمة بلدي', 'unitType': 'WEIGHT'}},
          {'qty': 1, 'unitPricePiasters': 50000, 'lineDiscountPiasters': 0, 'item': {'name': 'مكرونة ٤٠٠ جم'}},
        ]});
      }
      if (p == '/parties/1') {
        return _j({
          'party': {'id': 1, 'name': supplier ? 'مورد المراعي 38' : 'مروة عبد الرحيم على قاسم', 'kind': kind,
                    'phone': supplier ? '01111000038' : '01005539595'},
          'entries': [],
          'sales': [],
          'openingBalancePiasters': 0,
          'closingBalancePiasters': supplier ? 5880775 : 271249,
          'ledger': supplier
              ? [
                  {'kind': 'PURCHASE_RETURN', 'label': 'مرتجع شراء', 'at': '2026-06-21T09:00:00.000Z',
                   'debitPiasters': 62400, 'creditPiasters': 0, 'balancePiasters': -62400},
                  {'kind': 'PURCHASE', 'label': 'فاتورة شراء (آجل)', 'at': '2026-08-04T09:00:00.000Z',
                   'debitPiasters': 0, 'creditPiasters': 491192, 'balancePiasters': 428792},
                ]
              : [
                  {'kind': 'SALE', 'label': 'فاتورة آجلة 1', 'at': '2026-12-19T10:00:00.000Z',
                   'debitPiasters': 411760, 'creditPiasters': 0, 'balancePiasters': 411760},
                ],
          'boughtPiasters': supplier ? 17153773 : 452498,
          'paidPiasters': supplier ? 11272998 : 181249,
          'remainingPiasters': supplier ? 5880775 : 271249,
        });
      }
      return _j([]);
    }))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(
      // The shop's own theme: without it the text asks for no family and the
      // test font draws every word as a box.
      theme: buildTheme(Brightness.light),
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: PartiesScreen(api: api)),
    ));
    // Bounded pumps: the screen keeps timers running, and pumpAndSettle waits
    // on them forever instead of on a frame.
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 120));
    }
    await t.tap(find.byKey(const Key('party-1')));
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 120));
    }
  }

  /// The header's three figures are one arithmetic: what he bought, minus what
  /// he paid, is what he still owes once the carried-over balance is counted, and
  /// that is the sum of the plans' own remaining when nothing sits outside them.
  /// A picture is never taken from numbers that fail this.
  void requireConsistent({required int bought, required int paid, required int remaining,
      required List<Map> plans, int opening = 0}) {
    final planRemaining = plans.fold<int>(0, (a, p) => a + ((p['remainingPiasters'] as num?) ?? 0).toInt());
    if (bought - paid != remaining - opening) {
      fail('اشترى $bought − دفع $paid ≠ عليه $remaining (رصيد أول المدة $opening)');
    }
    if (remaining != planRemaining) {
      fail('عليه $remaining ≠ مجموع متبقي الخطط $planRemaining');
    }
  }

  testWidgets('customer statement with three plans', (t) async {
    if (dir == null) return;
    requireConsistent(bought: 452498, paid: 181249, remaining: 271249, plans: [planA, planB, planC]);
    await loadFonts();
    await pumpStatement(t, supplier: false);
    expect(find.byKey(const Key('instalmentsBlock')), findsOneWidget);
    expect(find.byKey(const Key('instPlan-2')), findsOneWidget);
    await capture(t, '$dir/customer-three-plans.png');
  });

  testWidgets('the plan tab carries the invoice items above the instalments', (t) async {
    if (dir == null) return;
    await loadFonts();
    await pumpStatement(t, supplier: false);
    // التاب الافتراضي = أول خطة فيها متأخر (فاتورة ١٢)، وفوق جدول أقساطها أصناف فاتورتها
    expect(find.byKey(const Key('instItems-0')), findsOneWidget);
    expect(find.text('زيت عافية ١ لتر'), findsOneWidget);
    await capture(t, '$dir/customer-plan-items.png');
  });

  testWidgets('supplier statement with the single toolbar row', (t) async {
    if (dir == null) return;
    await loadFonts();
    await pumpStatement(t, supplier: true);
    expect(find.byKey(const Key('purchaseEntry')), findsOneWidget);
    await capture(t, '$dir/supplier-statement.png');
  });
}
