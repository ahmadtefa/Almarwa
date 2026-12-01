import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/printing_pdf.dart';

/// Batch 5: the shelf count sheet is blind, and the shift sheet carries the shift figures as they are.
void main() {
  test('shelf count sheet rows carry item, code, shelf and an empty counted cell - never a system figure', () {
    final items = <Map<String, dynamic>>[
      {'id': 1, 'name': 'شاي', 'barcode': '100200', 'shelf': 'رف 1', 'stock': 37, 'minStock': 5, 'pricePiasters': 1200},
      {'id': 2, 'name': 'سكر', 'barcode': '300400', 'shelf': 'رف 2', 'stock': 0},
      {'id': 3, 'name': 'أرز', 'barcode': '', 'shelf': null, 'stock': 12},
    ];
    // the sheet is built from lines that carry name, code and shelf only
    final rows = shelfCountRows([for (final i in items) ShelfCountLine.of(i)]);
    expect(rows.length, 3);
    for (final r in rows) {
      expect(r.length, 4); // item, code, shelf, counted
      expect(r[3], ''); // the counted cell is empty on paper
    }
    expect(rows[0][0], 'شاي');
    expect(rows[0][1], '100200');
    expect(rows[0][2], 'رف 1');
    // the line type has no quantity field at all: the sheet is blind by construction
    expect(ShelfCountLine.of({'name': 'شاي', 'barcode': '1', 'shelf': 'رف', 'stock': 37}).name, 'شاي');
    // no cell repeats a quantity the system knows (37, 0, 12, 5)
    final flat = rows.expand((r) => r).join('|');
    for (final qty in ['37', '12']) {
      expect(flat.contains(qty), isFalse, reason: 'the sheet must not show the system quantity $qty');
    }
  });

  test('shift sheet rows are the shift screen numbers: float, takings, drawer out, expected, counted, difference', () {
    final summary = <String, dynamic>{
      'salesCount': 12, 'salesTotalPiasters': 120000, 'cashSalesPiasters': 120000, 'cardSalesPiasters': 0, 'creditSalesPiasters': 0,
      'floatPiasters': 50000, 'cashRefundsPiasters': 0, 'drawerExpensesPiasters': 10000, 'drawerPurchasesPiasters': 0,
      'customerSupplierCashPiasters': 0, 'expectedPiasters': 160000,
    };
    final rows = shiftRows(summary, countedPiasters: 159000, differencePiasters: -1000);
    final byLabel = {for (final r in rows) r[0]: r[1]};
    expect(byLabel['الفكة اللي فتحت بيها'], '500.00');
    expect(byLabel['مبيعات نقدي (بعد الباقي للعميل)'], '1,200.00');
    expect(byLabel['مصروفات من الدرج'], '-100.00');
    expect(byLabel['المفروض يكون في الدرج'], '1,600.00');
    expect(byLabel['المعدود'], '1,590.00');
    expect(byLabel['الفرق (عجز)'], '-10.00');
  });

  test('an open shift sheet has no counted or difference line', () {
    final rows = shiftRows({'salesCount': 1, 'salesTotalPiasters': 1000, 'cashSalesPiasters': 1000, 'cardSalesPiasters': 0, 'floatPiasters': 0, 'expectedPiasters': 1000});
    expect(rows.any((r) => r[0] == 'المعدود'), isFalse);
    expect(rows.any((r) => r[0].startsWith('الفرق')), isFalse);
  });
}
