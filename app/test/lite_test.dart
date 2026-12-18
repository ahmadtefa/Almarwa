import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/cart.dart';
import 'package:almarwa_lite/badge_scanner.dart';
import 'package:almarwa_lite/main.dart';
import 'package:almarwa_lite/printing_pdf.dart';
import 'package:almarwa_lite/receipts.dart';
import 'package:almarwa_lite/screens/expenses.dart';
import 'package:almarwa_lite/screens/parties.dart';
import 'package:almarwa_lite/screens/reports.dart';
import 'package:almarwa_lite/screens/returns.dart';
import 'package:almarwa_lite/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response js(Object o, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  imageTests();
  unitTests();
  partyTests();
  expenseTests();
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({'serverUrl': 'http://shop-pc:3100'}));

  test('barcode reader is told apart from typing', () {
    final s = BadgeScanner();
    var t = 0;
    for (final c in '9912345678'.split('')) { s.char(c, t); t += 10; }
    expect(s.enter(t), '9912345678');
    // a person typing slowly is not a scan
    for (final c in '99123456'.split('')) { s.char(c, t); t += 400; }
    expect(s.enter(t), isNull);
    // too short even if fast
    for (final c in 'abc'.split('')) { s.char(c, t); t += 5; }
    expect(s.enter(t), isNull);
  });

  test('text size steps stay in range and the theme has the KAYAN colours and font', () {
    expect(stepScale(1.0, 1), 1.05);
    expect(stepScale(1.4, 1), isNull);
    expect(stepScale(0.9, -1), isNull);
    expect(normalizeScale(9), 1.4);
    expect(normalizeScale(double.nan), 1.0);
    expect(scalePercent(1.15), '115%');
    final th = buildTheme(Brightness.light);
    expect(th.colorScheme.primary, Brand.primary);
    expect(th.textTheme.bodyMedium?.fontFamily, Brand.family);
    expect(buildTheme(Brightness.dark).colorScheme.primary, Brand.sky);
  });

  test('prefs: size and dark mode persist', () async {
    final p = Prefs();
    p.bigger(); p.setDark(true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final q = await Prefs.load();
    expect(q.scale, 1.05); expect(q.dark, isTrue);
  });

  test('receipts build for 80 mm, 58 mm, reprint and return', () async {
    ReceiptData mk({int mm = 80, bool ret = false, bool rep = false}) => ReceiptData(
        shopName: 'المروه', footer: 'شكراً', address: 'شارع التحرير', phone: '0100', cashier: 'منى', paperMm: mm, reprint: rep, isReturn: ret, refSale: ret ? 5 : null, reason: 'عيب',
        number: 7, at: DateTime(2026, 11, 29, 10, 5), lines: [ReceiptLine('شاي', '2', 1000, 2000)], subtotal: 2000, discount: 0, total: 2000, cash: 2000, card: 0, change: 0);
    for (final r in [mk(), mk(mm: 58), mk(rep: true), mk(ret: true)]) {
      expect(String.fromCharCodes((await buildReceiptPdf(r)).take(4)), '%PDF');
    }
    expect(String.fromCharCodes((await buildCardPdf('المروه', 'منى', '9912345678')).take(4)), '%PDF');
    expect(String.fromCharCodes((await buildTablePdf(shop: 'م', title: 'ت', period: 'ف', headers: ['أ', 'ب'], rows: [['1', '2']], totals: ['x', 'y'])).take(4)), '%PDF');
  });

  test('report tables and CSV', () {
    final d = {'rows': [{'day': '2026-11-29', 'count': 2, 'grossPiasters': 15000, 'cashPiasters': 10000, 'cardPiasters': 5000, 'discountPiasters': 0, 'returnsPiasters': 1000, 'netPiasters': 14000, 'profitPiasters': 4000}],
      'totals': {'count': 2, 'grossPiasters': 15000, 'cashPiasters': 10000, 'cardPiasters': 5000, 'discountPiasters': 0, 'returnsPiasters': 1000, 'netPiasters': 14000, 'profitPiasters': 4000}};
    final t = tableFor('day', d);
    expect(t.rows.single[2], '150.00');
    expect(t.totals![3], '0.00'); // منها ض.ق.م — the mock sale carries no tax
    expect(t.totals![4], '0.00'); // منها جملة
    expect(t.totals![9], '140.00'); // الصافي
    final csv = csvOf(t);
    expect(csv.startsWith('\uFEFF'), isTrue);
    expect(csv, contains('"150.00"'));
    expect(tableFor('shifts', {'rows': []}).rows, isEmpty);
    expect(parseInvoiceNumber('S123'), 123);
    expect(parseInvoiceNumber(' ١٢٣ '), 123);
    expect(parseInvoiceNumber('abc'), isNull);
  });

  testWidgets('login by card: a fast scan signs a cashier in without a password; owner sees all menus, cashier only sell and shift', (t) async {
    t.view.physicalSize = const Size(1280, 800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    String? badge;
    final client = MockClient((req) async {
      if (req.url.path == '/auth/badge-login') { badge = jsonDecode(req.body)['code']; return js({'token': 't', 'role': 'CASHIER', 'name': 'منى', 'mustChangePassword': false}, 201); }
      if (req.url.path == '/license') return js({'mode': 'licensed', 'daysLeft': null, 'seats': 5, 'machineId': 'x'});
      return js([]);
    });
    await t.pumpWidget(AlmarwaApp(api: Api('http://x', client: client), prefs: Prefs()));
    await t.pumpAndSettle();
    for (final ch in '9912345678'.split('')) {
      await t.sendKeyEvent(LogicalKeyboardKey.digit1, character: ch);
    }
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(badge, '9912345678');
    expect(find.byKey(const Key('nav-البيع')), findsOneWidget);
    expect(find.byKey(const Key('nav-الوردية')), findsOneWidget);
    await t.tap(find.byKey(const Key('nav-البيع')));
    await t.pumpAndSettle();
    for (final n in ['الأصناف', 'المخزون', 'التقارير', 'المستخدمون', 'الإعدادات', 'المرتجعات']) { expect(find.byKey(Key('nav-$n')), findsNothing); }
    expect(find.text('مرتجع بالرقم'), findsOneWidget);
    expect(find.textContaining('استدعاء معلّقة'), findsOneWidget);
  });

  testWidgets('owner menu, font size and dark mode buttons', (t) async {
    t.view.physicalSize = const Size(1280, 1100); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final client = MockClient((req) async {
      if (req.url.path == '/auth/login') return js({'token': 't', 'role': 'OWNER', 'name': 'صاحب', 'mustChangePassword': false}, 201);
      if (req.url.path == '/license') return js({'mode': 'licensed', 'daysLeft': null, 'seats': 5, 'machineId': 'x'});
      return js([]);
    });
    final prefs = Prefs();
    await t.pumpWidget(AlmarwaApp(api: Api('http://x', client: client), prefs: prefs));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('user')), 'admin');
    await t.enterText(find.byKey(const Key('pass')), 'x');
    await t.tap(find.byKey(const Key('loginBtn')));
    await t.pumpAndSettle();
    for (final n in ['البيع', 'الأصناف', 'المخزون', 'الوردية', 'التقارير', 'سجل العمليات', 'المستخدمون', 'الإعدادات']) { expect(find.byKey(Key('nav-$n')), findsOneWidget); }
    expect(find.byKey(const Key('nav-المرتجعات')), findsNothing);
    await t.tap(find.byKey(const Key('fontPlus')));
    await t.pump();
    expect(prefs.scale, 1.05);
    await t.tap(find.byKey(const Key('themeBtn')));
    await t.pumpAndSettle();
    expect(prefs.dark, isTrue);
    // The menu grows as batches add screens; bring the entry into view before
    // tapping it, so a new entry above it cannot push it out of the viewport.
    await t.ensureVisible(find.byKey(const Key('nav-المستخدمون')));
    // The theme change rebuilds the shell; settle it before the tap, otherwise
    // the tap can land on the frame from before the scroll.
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('nav-المستخدمون')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('newUser')), findsOneWidget);
  });

  testWidgets('returns screen: partial return, approval for a big one, receipt printed, back to sale', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    var needApproval = true;
    Map<String, dynamic>? sent;
    final sale = {'id': 9, 'number': 41, 'at': DateTime.now().toIso8601String(), 'status': 'POSTED', 'totalPiasters': 3000, 'subtotalPiasters': 3000, 'discountPiasters': 0, 'cashPiasters': 3000, 'cardPiasters': 0, 'changePiasters': 0, 'user': {'fullName': 'منى'},
      'lines': [{'id': 1, 'itemId': 1, 'qty': 3, 'returnedQty': 0, 'unitPricePiasters': 1000, 'lineDiscountPiasters': 0, 'item': {'name': 'شاي', 'unitType': 'PIECE'}}]};
    final client = MockClient((req) async {
      if (req.url.path == '/sales/41' && req.method == 'GET') return js(sale);
      if (req.url.path == '/sales/41/return') {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        if (needApproval && sent!['approver'] == null) return js({'message': 'مبلغ المرتجع أكبر من حد الكاشير. اطلب من المدير يكتب اسمه وكلمة مروره للموافقة.', 'code': 'NEEDS_APPROVAL'}, 403);
        return js({'returnNumber': 3, 'number': 41, 'at': DateTime.now().toIso8601String(), 'reason': sent!['reason'], 'refundPiasters': 2000, 'refundCashPiasters': 2000, 'refundCardPiasters': 0, 'lines': [{'saleLineId': 1, 'qty': 2, 'amountPiasters': 2000}]}, 201);
      }
      return js([]);
    });
    final api = Api('http://x', client: client)..token = 't';
    ReceiptData? printed;
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: ReturnsScreen(api: api, shop: ShopInfo(name: 'المروه'), print: (r) async => printed = r)));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('invoiceNo')), 'S41');
    await t.tap(find.byKey(const Key('findInvoice')));
    await t.pumpAndSettle();
    expect(find.text('شاي'), findsOneWidget);
    await t.tap(find.byKey(const Key('rl-1')));
    await t.pump();
    await t.tap(find.byKey(const Key('rq-1')));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, '2');
    await t.tap(find.text('تم'));
    await t.pumpAndSettle();
    expect(find.textContaining('تأكيد رد 20.00'), findsOneWidget);
    await t.tap(find.byKey(const Key('confirmReturn')));
    await t.pumpAndSettle();
    expect(find.text('محتاج موافقة مدير'), findsOneWidget);
    await t.enterText(find.byKey(const Key('apUser')), 'huda');
    await t.enterText(find.byKey(const Key('apPass')), 'pw');
    await t.tap(find.byKey(const Key('apOk')));
    await t.pumpAndSettle();
    expect(sent!['approver'], {'username': 'huda', 'password': 'pw'});
    expect(sent!['lines'], [{'saleLineId': 1, 'qty': 2}]);
    expect(find.byKey(const Key('returnDone')), findsOneWidget);
    expect(find.byKey(const Key('refundCash')), findsOneWidget);
    expect(find.byKey(const Key('refundCard')), findsNothing);
    await t.tap(find.byKey(const Key('printReturn')));
    await t.pumpAndSettle();
    expect(printed!.isReturn, isTrue);
    expect(printed!.total, 2000);
    expect(printed!.refSale, 41);
  });
}

void expenseTests() {
  testWidgets('expense form: pick type, amount, drawer tick, posts integer piasters', (t) async {
    Map<String, dynamic>? sent;
    final api = Api('http://x', client: MockClient((r) async {
      final j = {'content-type': 'application/json; charset=utf-8'};
      if (r.method == 'POST') { sent = jsonDecode(r.body); return http.Response('{"id":1}', 201, headers: j); }
      if (r.url.path == '/expenses/categories') return http.Response(jsonEncode([{'id': 1, 'name': 'إيجار'}, {'id': 2, 'name': 'مياه'}]), 200, headers: j);
      return http.Response(jsonEncode({'rows': [], 'totalPiasters': 0, 'byCategory': [], 'byDay': [], 'byMonth': []}), 200, headers: j);
    }));
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: ExpensesScreen(api: api))));
    await t.pumpAndSettle();
    expect(find.text('مفيش مصروفات في الفترة دي.'), findsOneWidget);
    await t.tap(find.byKey(const Key('addExpense')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('expCat')));
    await t.pumpAndSettle();
    await t.tap(find.text('مياه').last);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('expAmount')), '250.50');
    await t.tap(find.byKey(const Key('expDrawer')));
    await t.tap(find.byKey(const Key('expSave')));
    await t.pumpAndSettle();
    expect(sent!['categoryId'], 2);
    expect(sent!['amountPiasters'], 25050);
    expect(sent!['fromDrawer'], true);
  });
}

void partyTests() {
  testWidgets('customer statement and payment form', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    Map<String, dynamic>? sent;
    final api = Api('http://x', client: MockClient((r) async {
      final j = {'content-type': 'application/json; charset=utf-8'};
      if (r.method == 'POST') { sent = jsonDecode(r.body); return http.Response('{"id":1}', 201, headers: j); }
      if (r.url.path == '/parties') return http.Response(jsonEncode([{'id': 1, 'name': 'أحمد', 'kind': 'CUSTOMER'}]), 200, headers: j);
      return http.Response(jsonEncode({'party': {'id': 1, 'name': 'أحمد', 'kind': 'CUSTOMER'}, 'boughtPiasters': 30000, 'paidPiasters': 5000, 'remainingPiasters': 25000, 'entries': [], 'sales': []}), 200, headers: j);
    }));
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: PartiesScreen(api: api))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('party-1')));
    await t.pumpAndSettle();
    expect(find.textContaining('250.00'), findsWidgets);
    await t.tap(find.byKey(const Key('payEntry')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('entryAmount')), '100');
    await t.tap(find.byKey(const Key('entrySave')));
    await t.pumpAndSettle();
    expect(sent!['amountPiasters'], 10000);
    expect(sent!['kind'], 'PAYMENT');
    expect(sent!['method'], 'CASH'); // الافتراضي كاش
  });

  testWidgets('التحصيل بكارت: الطريقة بتتبعت CARD وخيار الدرج بيختفي', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    Map<String, dynamic>? sent;
    final api = Api('http://x', client: MockClient((r) async {
      final j = {'content-type': 'application/json; charset=utf-8'};
      if (r.method == 'POST') { sent = jsonDecode(r.body); return http.Response('{"id":1,"remainingPiasters":0}', 201, headers: j); }
      if (r.url.path == '/parties') return http.Response(jsonEncode([{'id': 1, 'name': 'أحمد', 'kind': 'CUSTOMER'}]), 200, headers: j);
      return http.Response(jsonEncode({'party': {'id': 1, 'name': 'أحمد', 'kind': 'CUSTOMER'}, 'boughtPiasters': 30000, 'paidPiasters': 5000, 'remainingPiasters': 25000, 'entries': [], 'sales': []}), 200, headers: j);
    }));
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: PartiesScreen(api: api))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('party-1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('payEntry')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('entryMethod')), findsOneWidget);
    expect(find.byKey(const Key('entryDrawer')), findsOneWidget); // كاش: خيار الدرج ظاهر
    await t.tap(find.text('كارت'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('entryDrawer')), findsNothing); // كارت: الدرج مالوش دعوة
    await t.enterText(find.byKey(const Key('entryAmount')), '100');
    await t.tap(find.byKey(const Key('entrySave')));
    await t.pumpAndSettle();
    expect(sent!['method'], 'CARD');
    expect(sent!['fromDrawer'], false);
  });

  testWidgets('goods typed by hand can be reversed from the statement; an invoice line cannot', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    String? path; Map<String, dynamic>? sent;
    final api = Api('http://x', client: MockClient((r) async {
      final j = {'content-type': 'application/json; charset=utf-8'};
      if (r.method == 'POST') { path = r.url.path; sent = jsonDecode(r.body); return http.Response('{"id":11}', 201, headers: j); }
      if (r.url.path == '/parties') return http.Response(jsonEncode([{'id': 1, 'name': 'شركة النيل', 'kind': 'SUPPLIER'}]), 200, headers: j);
      if (r.url.path == '/purchases') return http.Response(jsonEncode([]), 200, headers: j);
      return http.Response(jsonEncode({'party': {'id': 1, 'name': 'شركة النيل', 'kind': 'SUPPLIER'}, 'boughtPiasters': 1400000, 'paidPiasters': 0, 'remainingPiasters': 1400000,
        'entries': [
          {'id': 7, 'kind': 'PURCHASE', 'amountPiasters': 1000000, 'at': '2026-12-01T09:00:00.000Z', 'note': 'رصيد افتتاحي', 'drawerPiasters': 0, 'reversed': false, 'manual': true},
          {'id': 8, 'kind': 'PURCHASE', 'amountPiasters': 400000, 'at': '2026-12-02T09:00:00.000Z', 'note': 'فاتورة شراء 00000012', 'drawerPiasters': 0, 'reversed': false, 'manual': false}],
        'openingBalancePiasters': 0, 'closingBalancePiasters': 1400000,
        'ledger': [
          {'at': '2026-12-01T09:00:00.000Z', 'source': 'ENTRY', 'kind': 'PURCHASE', 'refId': 7, 'label': 'بضاعة اتسلمت (آجل)', 'note': 'رصيد افتتاحي', 'debitPiasters': 1000000, 'creditPiasters': 0, 'reversed': false, 'entryId': 7, 'balancePiasters': 1000000},
          {'at': '2026-12-02T09:00:00.000Z', 'source': 'INVOICE', 'kind': 'PURCHASE_INVOICE', 'refId': 12, 'label': 'فاتورة شراء (آجل)', 'note': 'فاتورة شراء 00000012', 'debitPiasters': 400000, 'creditPiasters': 0, 'reversed': false, 'balancePiasters': 1400000}],
        'sales': []}), 200, headers: j);
    }));
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: PartiesScreen(api: api))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('party-1')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('reverse-7')), findsOneWidget);
    expect(find.byTooltip('عكس البضاعة'), findsOneWidget);
    expect(find.byKey(const Key('reverse-8')), findsNothing); // an invoice line is corrected from the invoice
    await t.tap(find.byKey(const Key('reverse-7')));
    await t.pumpAndSettle();
    expect(find.text('عكس بضاعة'), findsWidgets);
    await t.enterText(find.byKey(const Key('reverseReason')), 'اتسجلت مرتين');
    await t.tap(find.byKey(const Key('reverseSave')));
    await t.pumpAndSettle();
    expect(path, '/parties/1/entry/7/reverse');
    expect(sent!['reason'], 'اتسجلت مرتين');
  });

  testWidgets('supplier in our favour reads «لينا عنده», and money back is typed with its reason', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    Map<String, dynamic>? sent;
    final api = Api('http://x', client: MockClient((r) async {
      final j = {'content-type': 'application/json; charset=utf-8'};
      if (r.method == 'POST') { sent = jsonDecode(r.body); return http.Response('{"id":12,"remainingPiasters":-30000,"flipped":true}', 201, headers: j); }
      if (r.url.path == '/parties') return http.Response(jsonEncode([{'id': 1, 'name': 'شركة النيل', 'kind': 'SUPPLIER'}]), 200, headers: j);
      return http.Response(jsonEncode({'party': {'id': 1, 'name': 'شركة النيل', 'kind': 'SUPPLIER'}, 'boughtPiasters': 40000, 'paidPiasters': 0, 'remainingPiasters': -30000, 'refundExcessPiasters': 70000,
        'entries': [
          {'id': 9, 'kind': 'SUPPLIER_REFUND', 'amountPiasters': 70000, 'at': '2026-12-03T09:00:00.000Z', 'note': 'رجّع زيادة', 'drawerPiasters': 0, 'reversed': false, 'manual': false}],
        'sales': []}), 200, headers: j);
    }));
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: PartiesScreen(api: api))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('party-1')));
    await t.pumpAndSettle();
    expect(find.text('لينا عنده'), findsWidgets); // never a bare minus sign
    expect(find.textContaining('-300'), findsNothing);
    // the two forms the owner types by hand are there, and the customer's opening balance is not offered to a supplier
    expect(find.byKey(const Key('refundEntry')), findsOneWidget);
    expect(find.byKey(const Key('openingEntry')), findsNothing);
    await t.tap(find.byKey(const Key('refundEntry')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('entryAmount')), findsOneWidget);
    await t.enterText(find.byKey(const Key('entryAmount')), '700');
    await t.enterText(find.byKey(const Key('entryNote')), 'رجّع زيادة');
    await t.tap(find.byKey(const Key('entrySave')));
    await t.pumpAndSettle();
    expect(sent!['kind'], 'SUPPLIER_REFUND');
    expect(sent!['amountPiasters'], 70000);
  });
}

void unitTests() {
  test('an item with no cost behind it is marked blind on the cart, and nothing else changes', () {
    final c = Cart();
    expect(c.hasBlind, isFalse);
    c.add(1, 'شاي', 1000);
    expect(c.hasBlind, isFalse);
    c.add(2, 'سكر', 500, blind: true);
    expect(c.hasBlind, isTrue);
    expect(c.total, 1500);
  });

  test('cart keeps piece and carton lines apart, sends unitId, survives hold/resume, price refresh per unit', () {
    final c = Cart();
    c.add(1, 'مياه', 500);
    c.add(1, 'مياه', 5400, unitId: 7, unitName: 'كرتونة');
    c.add(1, 'مياه', 5400, unitId: 7, unitName: 'كرتونة');
    expect(c.lines.length, 2);
    expect(c.lines[1].qty, 2);
    expect(c.total, 500 + 10800);
    final j = c.toSaleJson(cash: 11300, card: 0)['lines'] as List;
    expect(j[0].containsKey('unitId'), false);
    expect(j[1]['unitId'], 7);
    final back = Cart.fromJson(c.toJson());
    expect(back.lines[1].unitName, 'كرتونة');
    expect(back.lines[1].label, 'مياه (كرتونة)');
    expect(back.refreshPrices({1: 500}, unitPrices: {7: 6000}), ['مياه (كرتونة)']);
    expect(back.total, 500 + 12000);
    back.setQty(1, 0, unitId: 7);
    expect(back.lines.length, 1);
  });
}

void imageTests() {
  test('item picture is fetched once per version and cached', () async {
    var calls = 0;
    final api = Api('http://x', client: MockClient((r) async {
      calls++;
      return http.Response(jsonEncode({'data': base64Encode([1, 2, 3]), 'v': 5}), 200, headers: {'content-type': 'application/json'});
    }));
    expect(await api.images.load(api, 1, null), isNull);
    expect(calls, 0);
    expect(await api.images.load(api, 1, 5), [1, 2, 3]);
    await api.images.load(api, 1, 5);
    expect(calls, 1);
    await api.images.load(api, 1, 6);
    expect(calls, 2);
    api.photo = null;
    api.logout();
    await api.images.load(api, 1, 6);
    expect(calls, 3);
  });
}
