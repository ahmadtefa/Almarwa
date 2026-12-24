import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/receipts.dart';
import 'package:almarwa_lite/screens/parties.dart';

/// كشف الحساب من الفاتورة: جدول الفواتير (كاش وآجل) وأقرب قسط جاي فوق، والدوس على فاتورة آجلة
/// بيفتح تابها في قسم التقسيط. وبراند الفاتورة: اسم ولوجو القسم اللي الفاتورة اتطبعت فيه.
void main() {
  http.Response js(Object o, [int code = 200]) =>
      http.Response(jsonEncode(o), code, headers: {'content-type': 'application/json; charset=utf-8'});

  Map<String, dynamic> planOf(int saleNumber, int paidCount) => {
        'id': saleNumber, 'partyId': 1, 'saleNumber': saleNumber, 'at': '2026-10-0${saleNumber - 41}T10:00:00.000Z',
        'totalPiasters': 162500, 'downPiasters': 0, 'count': 6, 'every': 'MONTH',
        'remainingPiasters': 108332, 'lateCount': 1, 'nextDueAt': '2026-12-01T00:00:00.000Z', 'nextPiasters': 27083,
        'installments': [
          for (var i = 1; i <= 6; i++)
            {'id': i, 'seq': i, 'dueAt': '2026-${(8 + i).toString().padLeft(2, '0')}-01T00:00:00.000Z', 'amountPiasters': 27083,
              'paidAt': i <= paidCount ? '2026-${(8 + i).toString().padLeft(2, '0')}-02T10:00:00.000Z' : null,
              'status': i <= paidCount ? 'PAID' : (i == paidCount + 1 ? 'LATE' : 'DUE')},
        ],
      };

  final plan42 = planOf(42, 3);
  final plan43 = planOf(43, 1);

  Map<String, dynamic> invoice(int number, int total, int paid, int remaining, Map<String, dynamic>? plan) => {
        'number': number, 'at': '2026-08-0${number - 40}T10:00:00.000Z', 'totalPiasters': total, 'paidPiasters': paid,
        'remainingPiasters': remaining, 'returnedPiasters': 0, 'plan': plan,
      };

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(1366, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/parties') return js([{'id': 1, 'name': 'مروة عبد الرحيم', 'kind': 'CUSTOMER', 'phone': '01005539595', 'purchasesPiasters': 1625000}]);
      if (p == '/parties/balances') return js({'rows': [{'id': 1, 'name': 'مروة عبد الرحيم', 'kind': 'CUSTOMER', 'remainingPiasters': 108332}]});
      if (p == '/installments/customers') return js({'rows': [plan42, plan43], 'lateCount': 1, 'latePiasters': 27083});
      if (p == '/installments') return js([plan43, plan42]);
      if (p.startsWith('/loyalty/phones')) return js([]);
      if (p.startsWith('/loyalty')) return js({'totalPiasters': 0, 'missingPhone': false, 'tier': null, 'nextTier': null, 'toNextPiasters': 0, 'hasReset': false});
      if (p == '/settings') return js({'shopName': 'سوبر ماركت المروه', 'brandName': 'مروه لايت للملابس', 'brandLogo': null});
      if (p == '/settings/logo') return js({'data': null});
      if (p.startsWith('/sales/')) {
        return js({'number': 42, 'at': '2026-09-01T10:00:00.000Z', 'discountPiasters': 0, 'lines': [
          {'item': {'name': 'زيت عافية', 'unitType': 'PIECE'}, 'qty': 1, 'unitPricePiasters': 162500, 'lineDiscountPiasters': 0},
        ]});
      }
      if (p == '/parties/1') {
        return js({
          'party': {'id': 1, 'name': 'مروة عبد الرحيم', 'kind': 'CUSTOMER', 'phone': '01005539595'},
          'entries': [], 'sales': [], 'boughtPiasters': 300000, 'paidPiasters': 100000, 'remainingPiasters': 108332,
          'openingBalancePiasters': 0, 'closingBalancePiasters': 0, 'periodDebitPiasters': 0, 'periodCreditPiasters': 0,
          'invoices': [
            // فاتورة كاش: مش على الحساب، ولازم تظهر في كشفه برضه
            invoice(41, 50000, 50000, 0, null),
            invoice(42, 162500, 54167, 108332, plan42),
            invoice(43, 162500, 54167, 108332, plan43),
          ],
          'nextDueAt': '2026-12-01T00:00:00.000Z', 'nextPiasters': 27083, 'nextSaleNumber': 42,
          'lateCount': 1, 'latePiasters': 27083,
        });
      }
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

  testWidgets('كشف العميل: كل فواتيره — كاش وآجل — بأرقامها ومدفوعها ومتبقيها', (t) async {
    await pump(t);
    expect(find.byKey(const Key('statementInvoices')), findsOneWidget);
    // التلاتة موجودين: الكاش (41) والآجلين (42 و43)
    expect(find.byKey(const Key('stmtInvoice-41')), findsOneWidget);
    expect(find.byKey(const Key('stmtInvoice-42')), findsOneWidget);
    expect(find.byKey(const Key('stmtInvoice-43')), findsOneWidget);
    // الفاتورة الكاش مكتوب عليها إنها كاش، مش صف فاضي
    expect(find.textContaining('كاش'), findsWidgets);
    // وفوق: أقرب قسط جاي والمتأخر
    expect(find.byKey(const Key('stmtNextInstalment')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('stmtNextInstalment'))).data, contains('2026-12-01'));
    expect(t.widget<Text>(find.byKey(const Key('stmtNextInstalment'))).data, contains('270.83'));
    expect(find.byKey(const Key('stmtLate')), findsOneWidget);
  });

  testWidgets('الدوس على فاتورة آجلة بيفتح تابها في قسم التقسيط', (t) async {
    await pump(t);
    expect(find.byKey(const Key('instalmentsBlock')), findsOneWidget);
    // تابين: فاتورتين آجلتين
    expect(find.byKey(const Key('instTab-0')), findsOneWidget);
    expect(find.byKey(const Key('instTab-1')), findsOneWidget);

    // البلوك اللي تحت التابات بيعرض فاتورة واحدة بس: اللي تابها مختار
    bool blockShows(String no) => find.byWidgetPredicate((w) =>
        w is Text && w.key is ValueKey<String> &&
        (w.key as ValueKey<String>).value.startsWith('instPlanNo') && (w.data ?? '').contains(no)).evaluate().isNotEmpty;

    // الدوس على 42 بيعرض أقساطها، والدوس على 43 بيعرض أقساطها — الاتجاهين بيشتغلوا
    // السطر ممكن يبقى تحت الطية في شاشة صغيرة: بننزّل عليه الأول وبعدين بندوس
    await t.ensureVisible(find.byKey(const Key('stmtInvoice-42')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('stmtInvoice-42')));
    await t.pumpAndSettle();
    expect(blockShows('00000042'), isTrue);
    expect(blockShows('00000043'), isFalse);
    await t.ensureVisible(find.byKey(const Key('stmtInvoice-43')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('stmtInvoice-43')));
    await t.pumpAndSettle();
    expect(blockShows('00000043'), isTrue);
    expect(blockShows('00000042'), isFalse);
  });

  test('فاتورة قسم بتطبع اسمها ولوجوها، مش براند القسم المفتوح وقت الطباعة', () {
    final shop = ShopInfo(name: 'مروه للشنط', footer: 'شكراً', logoB64: 'SHOPLOGO');
    final sale = <String, dynamic>{
      'number': 7, 'at': '2026-10-01T10:00:00.000Z', 'lines': [], 'subtotalPiasters': 1000, 'discountPiasters': 0,
      'totalPiasters': 1000, 'cashPiasters': 1000, 'cardPiasters': 0, 'changePiasters': 0,
      'brand': {'name': 'مروه لايت للملابس', 'logo': 'SU5WT0lDRQ=='},
    };
    final r = receiptFromSale(sale, shop);
    expect(r.shopName, 'مروه لايت للملابس');
    expect(r.logo, isNotNull);
    // فاتورة قديمة من غير نسخة براند: بترجع لاسم ولوجو المحل زي ما هم
    final old = receiptFromSale({...sale}..remove('brand'), shop);
    expect(old.shopName, 'مروه للشنط');
  });
}
