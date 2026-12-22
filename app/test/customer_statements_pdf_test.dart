// كشف حساب العملاء: صفوف الجداول اللي على الورق، والورقة نفسها لما SHOT_DIR يتحدد.
// الصفوف بتتحسب من نفس شكل اللي السيرفر بيرجّعه من /parties/statements، مش من أرقام مكتوبة بإيد في الشاشة.
import 'dart:io';

import 'package:almarwa_lite/customer_statements.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _row() => {
      'id': 7,
      'name': 'أحمد عبد الرحمن',
      'phone': '01001234567',
      'code': 'C-1042',
      'address': 'شارع الجمهورية، المنيا',
      'boughtPiasters': 80000,
      'paidPiasters': 45000,
      'remainingPiasters': 35000,
      'openingPiasters': 40000,
      'invoices': [
        {'number': 118, 'at': '2026-12-02T10:15:00.000Z', 'totalPiasters': 50000, 'paidPiasters': 20000, 'remainingPiasters': 30000, 'returnedPiasters': 0},
        {'number': 124, 'at': '2026-12-07T12:40:00.000Z', 'totalPiasters': 30000, 'paidPiasters': 10000, 'remainingPiasters': 20000, 'returnedPiasters': 0},
      ],
      'payments': [
        {'at': '2026-12-05T09:00:00.000Z', 'amountPiasters': 15000, 'method': 'CASH', 'note': 'دفعة أولى', 'reversed': false},
        {'at': '2026-12-06T09:00:00.000Z', 'amountPiasters': 5000, 'method': 'CARD', 'note': '', 'reversed': true},
      ],
      'plans': [
        {
          'saleNumber': 124, 'totalPiasters': 20000, 'downPiasters': 10000, 'count': 4, 'every': 'MONTH',
          'installments': [
            {'seq': 1, 'dueAt': '2026-01-07T00:00:00.000Z', 'amountPiasters': 5000, 'paidAt': '2026-01-06T00:00:00.000Z'},
            {'seq': 2, 'dueAt': '2026-02-07T00:00:00.000Z', 'amountPiasters': 5000, 'paidAt': null},
          ],
        },
      ],
    };

void main() {
  final today = DateTime(2026, 3, 1);

  test('invoice rows: the number as the customer knows it, and what was paid at the invoice', () {
    final rows = invoiceRows(_row()['invoices'] as List);
    expect(rows.length, 2);
    expect(rows[0][0], '00000118');
    expect(rows[0][2], '500.00');
    expect(rows[0][3], '200.00');
    expect(rows[0][4], '300.00');
    expect(rows[1][0], '00000124');
  });

  test('payment rows: every amount he paid with its date, and a reversed one says so', () {
    final rows = paymentRows(_row()['payments'] as List);
    expect(rows.length, 2);
    expect(rows[0][1], '150.00');
    expect(rows[0][2], 'نقدي');
    expect(rows[0][3], 'دفعة أولى');
    expect(rows[1][2], 'كارت');
    expect(rows[1][3], contains('معكوسة'));
  });

  test('instalment rows: each instalment with its due date and its state', () {
    final rows = installmentRows(_row()['plans'] as List, today);
    expect(rows.length, 2);
    expect(rows[0][0], '00000124');
    expect(rows[0][1], '1/4');
    expect(rows[0][3], '50.00');
    expect(rows[0][4], startsWith('مسدد'));
    // معاده عدّى ومش مسدد: متأخر، مش «مستحق»
    expect(rows[1][4], 'متأخر');
  });

  test('the paper reads chronologically: the oldest invoice first, whatever order the server sent', () {
    // السيرفر بيرجّع الأحدث الأول (زي الشاشة)؛ الورق لازم يطلع الأقدم الأول
    final newestFirst = [
      {'number': 124, 'at': '2026-12-07T12:40:00.000Z', 'totalPiasters': 30000, 'paidPiasters': 10000, 'remainingPiasters': 20000},
      {'number': 118, 'at': '2026-12-02T10:15:00.000Z', 'totalPiasters': 50000, 'paidPiasters': 20000, 'remainingPiasters': 30000},
    ];
    expect(invoiceRows(newestFirst).map((r) => r[0]).toList(), ['00000118', '00000124']);
    // ونفس الترتيب لخطط التقسيط: خطة الفاتورة الأقدم الأول
    final plans = [
      {'saleNumber': 124, 'count': 2, 'installments': [{'seq': 1, 'dueAt': '2026-12-20T00:00:00.000Z', 'amountPiasters': 5000, 'paidAt': null}]},
      {'saleNumber': 118, 'count': 2, 'installments': [{'seq': 1, 'dueAt': '2026-12-10T00:00:00.000Z', 'amountPiasters': 5000, 'paidAt': null}]},
    ];
    expect(installmentRows(plans, today).map((r) => r[0]).toList(), ['00000118', '00000124']);
  });

  test('an instalment that is not due yet is neither paid nor late', () {
    final plan = [
      {'saleNumber': 5, 'count': 2, 'installments': [{'seq': 2, 'dueAt': '2026-04-07T00:00:00.000Z', 'amountPiasters': 5000, 'paidAt': null}]},
    ];
    expect(installmentRows(plan, today).first[4], 'مستحق');
  });

  // الورقة نفسها: بتتكتب على القرص لما SHOT_DIR يتحدد، عشان تتراجع بالعين مش بالوصف.
  final dir = Platform.environment['SHOT_DIR'];
  testWidgets('the customers statement PDF', skip: dir == null, (t) async {
    final pdf = await buildCustomerStatementsPdf(
      shop: 'سوبر ماركت المروه',
      period: 'من أول حركة إلى 22/12/2026',
      rows: [_row(), {'id': 8, 'name': 'منى صابر', 'phone': '01000000099', 'code': '', 'address': '',
        'boughtPiasters': 0, 'paidPiasters': 0, 'remainingPiasters': 0, 'openingPiasters': 0,
        'invoices': const [], 'payments': const [], 'plans': const []}],
    );
    File('$dir/customers-statement.pdf').writeAsBytesSync(pdf);
    expect(pdf.length, greaterThan(1000));
  });
}
