import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/parties.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200,
    headers: {'content-type': 'application/json; charset=utf-8'});

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates, home: Scaffold(body: child));

/// The statement the server sends back for the whole account: opening balance, a credit sale, a payment, a return,
/// and a payment that was reversed. The running balance ends on the same number as «المتبقي».
Map<String, dynamic> _fullStatement({required bool supplier}) => {
      'party': {'id': 1, 'name': supplier ? 'شركة النيل' : 'حسن الجزار', 'kind': supplier ? 'SUPPLIER' : 'CUSTOMER', 'phone': '01000000111'},
      'boughtPiasters': supplier ? 900000 : 30000,
      'paidPiasters': supplier ? 650000 : 20000,
      'remainingPiasters': 110000,
      'openingBalancePiasters': 0,
      'closingBalancePiasters': 110000,
      'periodDebitPiasters': 134000,
      'periodCreditPiasters': 24000,
      'from': null,
      'to': null,
      'entries': [
        {'id': 3, 'kind': 'PAYMENT', 'amountPiasters': 10000, 'at': '2026-12-03T08:00:00.000Z', 'note': '', 'drawerPiasters': 0, 'reversed': false, 'manual': false},
        {'id': 5, 'kind': 'PAYMENT', 'amountPiasters': 4000, 'at': '2026-12-05T08:00:00.000Z', 'note': '', 'drawerPiasters': 0, 'reversed': true, 'manual': false},
        {'id': 6, 'kind': 'PAYMENT_REVERSAL', 'amountPiasters': 4000, 'at': '2026-12-06T08:00:00.000Z', 'note': 'عكس دفعة', 'drawerPiasters': 0, 'reversed': false, 'manual': false},
      ],
      'ledger': [
        {'at': '2026-12-01T08:00:00.000Z', 'source': 'ENTRY', 'kind': 'OPENING', 'refId': 1, 'label': 'رصيد افتتاحي', 'note': 'رصيد من البرنامج القديم', 'debitPiasters': 100000, 'creditPiasters': 0, 'reversed': false, 'entryId': 1, 'balancePiasters': 100000},
        {'at': '2026-12-02T08:00:00.000Z', 'source': 'INVOICE', 'kind': 'SALE_CREDIT', 'refId': 1, 'label': 'فاتورة آجلة', 'note': 'فاتورة 00000012 من إجمالي 500.00، آجل 300.00', 'debitPiasters': 30000, 'creditPiasters': 0, 'reversed': false, 'balancePiasters': 130000},
        {'at': '2026-12-03T08:00:00.000Z', 'source': 'ENTRY', 'kind': 'PAYMENT', 'refId': 3, 'label': 'دفعة', 'note': '', 'debitPiasters': 0, 'creditPiasters': 10000, 'reversed': false, 'entryId': 3, 'balancePiasters': 120000},
        {'at': '2026-12-04T08:00:00.000Z', 'source': 'RETURN', 'kind': 'SALE_RETURN', 'refId': 1, 'label': 'مرتجع', 'note': 'مرتجع 00000001 على فاتورة 00000012', 'debitPiasters': 0, 'creditPiasters': 10000, 'reversed': false, 'balancePiasters': 110000},
        {'at': '2026-12-05T08:00:00.000Z', 'source': 'ENTRY', 'kind': 'PAYMENT', 'refId': 5, 'label': 'دفعة', 'note': '', 'debitPiasters': 0, 'creditPiasters': 4000, 'reversed': true, 'entryId': 5, 'balancePiasters': 106000},
        {'at': '2026-12-06T08:00:00.000Z', 'source': 'ENTRY', 'kind': 'PAYMENT_REVERSAL', 'refId': 6, 'label': 'عكس دفعة', 'note': 'عكس دفعة 2026-12-05: اتسجلت غلط', 'debitPiasters': 4000, 'creditPiasters': 0, 'reversed': false, 'entryId': 6, 'balancePiasters': 110000},
      ],
      'sales': [],
    };

void main() {
  testWidgets('the statement reads oldest first, shows the running balance, and its last figure is «المتبقي»', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1400, 1000); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    String? lastUrl;
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/settings') return _j({'shopName': 'سوبر ماركت المروه'});
      if (p == '/settings/logo') return _j({'data': null});
      if (p == '/parties') return _j([{'id': 1, 'name': 'حسن الجزار', 'phone': '01000000111', 'kind': 'CUSTOMER', 'purchasesPiasters': 30000}]);
      if (p == '/parties/balances') return _j({'rows': [{'id': 1, 'name': 'حسن الجزار', 'kind': 'CUSTOMER', 'remainingPiasters': 110000}]});
      if (p == '/parties/1') { lastUrl = '${r.url}'; return _j(_fullStatement(supplier: false)); }
      if (p.startsWith('/loyalty/phone/')) return _j({'totalPiasters': 0, 'tier': null, 'nextTier': null, 'toNextPiasters': 0, 'hasReset': false});
      return _j([]);
    }));
    await t.pumpWidget(_wrap(PartiesScreen(api: api)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('party-1')));
    await t.pumpAndSettle();

    // the account is opened for the whole history, so no period is sent
    expect(lastUrl, 'http://x/parties/1');
    // «المتبقي» and «رصيد آخر المدة» are the same number, to the piaster
    expect(find.byKey(const Key('remaining')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('remaining'))).data, '1,100.00');
    expect(find.byKey(const Key('closingBalance')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('closingBalance')), matching: find.text('1,100.00')), findsOneWidget);
    expect(find.byKey(const Key('openingBalance')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('openingBalance')), matching: find.text('0.00')), findsOneWidget);
    // nothing is hidden behind a filter, so no second «today» line
    expect(find.byKey(const Key('currentRemaining')), findsNothing);

    // six movements, the oldest at the top
    for (var i = 0; i < 6; i++) { expect(find.byKey(Key('ledger-$i')), findsOneWidget); }
    expect(find.byKey(const Key('ledger-6')), findsNothing);
    final labels = ['رصيد افتتاحي', 'فاتورة آجلة', 'دفعة', 'مرتجع', 'دفعة', 'عكس دفعة'];
    double lastY = -1;
    for (var i = 0; i < labels.length; i++) {
      final row = find.byKey(Key('ledger-$i'));
      expect(find.descendant(of: row, matching: find.text(labels[i])), findsOneWidget, reason: 'الحركة رقم ${i + 1} هي «${labels[i]}»');
      final y = t.getTopLeft(row).dy;
      expect(y, greaterThan(lastY), reason: '«${labels[i]}» لازم يكون تحت اللي قبله: الكشف من الأقدم للأحدث');
      lastY = y;
    }
    // the reversed payment is still on the paper, struck through, and its cancelling line is under it
    expect(find.text('معكوسة'), findsOneWidget);
    expect(t.widget<Text>(find.text('معكوسة')), isNotNull);
    // the running balance ends on 1,100.00 in the last row itself
    expect(find.descendant(of: find.byKey(const Key('ledger-5')), matching: find.text('1,100.00')), findsOneWidget);
    // the reversal can be made from the line it belongs to, not from the line that cancels it
    expect(find.byKey(const Key('reverse-5')), findsNothing);
    expect(find.byKey(const Key('reverse-3')), findsOneWidget);
  });

  testWidgets('a period asks the server for its own two days and shows «رصيد أول المدة» for it', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1400, 1000); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    String? lastUrl;
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/settings') return _j({'shopName': 'سوبر ماركت المروه'});
      if (p == '/settings/logo') return _j({'data': null});
      if (p == '/parties') return _j([{'id': 1, 'name': 'حسن الجزار', 'phone': '01000000111', 'kind': 'CUSTOMER', 'purchasesPiasters': 30000}]);
      if (p == '/parties/balances') return _j({'rows': []});
      if (p.startsWith('/loyalty/phone/')) return _j({'totalPiasters': 0, 'tier': null, 'nextTier': null, 'toNextPiasters': 0, 'hasReset': false});
      if (p == '/parties/1') {
        lastUrl = '${r.url}';
        final filtered = r.url.queryParameters.containsKey('from') || r.url.queryParameters.containsKey('to');
        if (!filtered) return _j(_fullStatement(supplier: false));
        // a period that stops on 3 December: everything before it is the opening balance
        return _j({
          'party': {'id': 1, 'name': 'حسن الجزار', 'kind': 'CUSTOMER'},
          'boughtPiasters': 30000, 'paidPiasters': 20000, 'remainingPiasters': 110000,
          'openingBalancePiasters': 130000, 'closingBalancePiasters': 120000,
          'periodDebitPiasters': 0, 'periodCreditPiasters': 10000,
          'from': '2026-12-03', 'to': '2026-12-03',
          'entries': _fullStatement(supplier: false)['entries'],
          'ledger': [
            {'at': '2026-12-03T08:00:00.000Z', 'source': 'ENTRY', 'kind': 'PAYMENT', 'refId': 3, 'label': 'دفعة', 'note': '',
              'debitPiasters': 0, 'creditPiasters': 10000, 'reversed': false, 'entryId': 3, 'balancePiasters': 120000},
          ],
          'sales': [],
        });
      }
      return _j([]);
    }));
    await t.pumpWidget(_wrap(PartiesScreen(api: api)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('party-1')));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const Key('statementFrom')));
    await t.pumpAndSettle();
    // the calendar opens on today; confirm it, and the period starts there
    await t.tap(find.descendant(of: find.byType(DatePickerDialog), matching: find.byType(TextButton)).last);
    await t.pumpAndSettle();
    expect(lastUrl, contains('from='));
    // with no end chosen yet the period runs to today, so only the start is sent
    expect(lastUrl, isNot(contains('to=')));
    await t.tap(find.byKey(const Key('statementTo')));
    await t.pumpAndSettle();
    await t.tap(find.descendant(of: find.byType(DatePickerDialog), matching: find.byType(TextButton)).last);
    await t.pumpAndSettle();
    expect(lastUrl, allOf(contains('from='), contains('to=')));

    // the period's own opening balance is on top, its closing under the movements
    expect(find.descendant(of: find.byKey(const Key('openingBalance')), matching: find.text('1,300.00')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('closingBalance')), matching: find.text('1,200.00')), findsOneWidget);
    // and the account's own «المتبقي» is still there, said out loud when the period stops before today
    expect(find.byKey(const Key('currentRemaining')), findsOneWidget);
    expect(find.textContaining('1,100.00'), findsWidgets);

    // clearing the period asks for the whole account again
    await t.tap(find.byKey(const Key('statementClear')));
    await t.pumpAndSettle();
    expect(lastUrl, 'http://x/parties/1');
    expect(find.byKey(const Key('currentRemaining')), findsNothing);
  });

  testWidgets('a supplier statement reads «علينا» and «لينا عنده», never a bare minus', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1400, 1000); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/settings') return _j({'shopName': 'سوبر ماركت المروه'});
      if (p == '/settings/logo') return _j({'data': null});
      if (p == '/parties') return _j([{'id': 1, 'name': 'شركة النيل', 'kind': 'SUPPLIER', 'purchasesPiasters': 900000}]);
      if (p == '/parties/balances') return _j({'rows': []});
      if (p == '/purchases') return _j([]);
      if (p == '/parties/1') return _j({
        'party': {'id': 1, 'name': 'شركة النيل', 'kind': 'SUPPLIER', 'phone': '01111222233'},
        'boughtPiasters': 900000, 'paidPiasters': 650000, 'remainingPiasters': -30000,
        'openingBalancePiasters': 0, 'closingBalancePiasters': -30000, 'periodDebitPiasters': 40000, 'periodCreditPiasters': 70000,
        'entries': const [],
        'ledger': [
          {'at': '2026-12-11T08:00:00.000Z', 'source': 'INVOICE', 'kind': 'PURCHASE_INVOICE', 'refId': 1, 'label': 'فاتورة شراء (آجل)', 'note': 'فاتورة شراء 00000021 من إجمالي 400.00، مدفوع عند الاستلام 0.00',
            'debitPiasters': 40000, 'creditPiasters': 0, 'reversed': false, 'balancePiasters': 40000},
          {'at': '2026-12-12T08:00:00.000Z', 'source': 'ENTRY', 'kind': 'SUPPLIER_REFUND', 'refId': 9, 'label': 'مبلغ رجع من المورّد زيادة (رصيد لينا)', 'note': 'رجّع زيادة',
            'debitPiasters': 0, 'creditPiasters': 70000, 'reversed': false, 'entryId': 9, 'balancePiasters': -30000},
        ],
        'sales': [],
      });
      return _j([]);
    }));
    await t.pumpWidget(_wrap(PartiesScreen(api: api, kind: 'SUPPLIER')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('party-1')));
    await t.pumpAndSettle();

    expect(find.text('لينا عنده'), findsWidgets);
    // the headline never shows a bare minus; the running balance column keeps the accounting sign and says what it means
    expect(t.widget<Text>(find.byKey(const Key('remaining'))).data, '300.00');
    expect(find.byKey(const Key('ledgerHint')), findsOneWidget);
    expect(find.textContaining('فلوسنا عنده'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('closingBalance')), matching: find.text('300.00')), findsOneWidget);
    expect(find.byKey(const Key('statementPrint')), findsOneWidget);
  });
}
