import 'package:almarwa_lite/screens/reports.dart';
import 'package:almarwa_lite/printing_pdf.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // أحمد: الإجمالي يبقى أول صف في أي تقرير — يشوفه من غير سكرول
  final t = ReportTable('تقرير', ['أ', 'ب'], [['١', '٢'], ['٣', '٤']], totals: ['الإجمالي', '١٠']);

  test('csv: the total is the first row after the headers (and still last)', () {
    final lines = csvOf(t).replaceAll('﻿', '').trim().split('\r\n');
    expect(lines[0], '"أ","ب"');
    expect(lines[1], '"الإجمالي","١٠"');
    expect(lines.last, '"الإجمالي","١٠"');
    expect(lines.length, 1 + 1 + 2 + 1); // headers + top total + 2 rows + bottom total
  });

  test('pdf: a table with a total still builds (total row first)', () async {
    final bytes = await buildTablePdf(shop: 'محل', title: t.title, period: 'اليوم', headers: t.headers, rows: t.rows, totals: t.totals);
    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    final noTotals = await buildTablePdf(shop: 'محل', title: t.title, period: 'اليوم', headers: t.headers, rows: t.rows);
    expect(String.fromCharCodes(noTotals.take(4)), '%PDF');
  });
}
