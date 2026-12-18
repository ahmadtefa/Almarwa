// Writes the statement PDF itself when SHOT_DIR is set, so the paper is looked at, not assumed.
import 'dart:io';
import 'package:almarwa_lite/printing_pdf.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final dir = Platform.environment['SHOT_DIR'];
  testWidgets('statement pdf', skip: dir == null, (t) async {
    final rows = <List<String>>[
      ['01/12/2026', 'رصيد افتتاحي - رصيد من البرنامج القديم', '1,500.00', '', '1,500.00'],
      ['02/12/2026', 'فاتورة آجلة - فاتورة 00000118 من إجمالي 512.55، آجل 362.55', '362.55', '', '1,862.55'],
      ['05/12/2026', 'دفعة', '', '1,000.00', '862.55'],
      ['07/12/2026', 'فاتورة آجلة - فاتورة 00000124 من إجمالي 450.00، آجل 300.00', '300.00', '', '1,162.55'],
      ['08/12/2026', 'مرتجع - مرتجع 00000009 على فاتورة 00000124', '', '202.55', '960.00'],
      ['09/12/2026', 'دفعة  (معكوسة)', '', '500.00', '460.00'],
      ['09/12/2026', 'عكس دفعة - عكس دفعة 2026-12-09: اتسجلت على الحساب الغلط', '500.00', '', '960.00'],
      ['11/12/2026', 'فاتورة آجلة - فاتورة 00000131 من إجمالي 414.00، آجل 414.00', '414.00', '', '1,374.00'],
    ];
    final pdf = await buildStatementPdf(shop: 'سوبر ماركت المروه', title: 'كشف حساب عميل', partyName: 'أحمد عبد الرحمن',
      phone: '01001234567', period: 'من أول الحركات إلى النهارده', openingPiasters: 0, rows: rows, closingPiasters: 137400);
    File('$dir/statement.pdf').writeAsBytesSync(pdf);
  });
}
