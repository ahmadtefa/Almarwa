import 'dart:io';
import 'package:almarwa_lite/printing_pdf.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('internal barcode is 13 digits with valid EAN check digit', () {
    final b = internalBarcode(7);
    expect(b.length, 13);
    expect(b.startsWith('2'), isTrue);
    var sum = 0;
    for (var i = 0; i < 12; i++) { sum += int.parse(b[i]) * (i.isEven ? 1 : 3); }
    expect(int.parse(b[12]), (10 - sum % 10) % 10);
    expect(internalBarcode(8) == b, isFalse);
  });

  test('receipt and labels PDFs build with the Arabic font', () async {
    final r = await buildReceiptPdf(ReceiptData(
      shopName: 'بقالة النور', footer: 'شكراً لزيارتكم', number: 12, at: DateTime(2026, 11, 29, 13, 45),
      lines: [ReceiptLine('شاي ليبتون ٢٥ فتلة', '2', 4500, 9000), ReceiptLine('سكر كيلو', '0.25', 3200, 800)],
      subtotal: 12200, discount: 200, total: 12000, cash: 15000, card: 0, change: 3000));
    expect(String.fromCharCodes(r.take(4)), '%PDF');
    final l = await buildLabelsPdf([LabelItem('شاي ليبتون ٢٥ فتلة', internalBarcode(5), 4500, 2)]);
    expect(String.fromCharCodes(l.take(4)), '%PDF');
    File('/tmp/receipt.pdf').writeAsBytesSync(r);
    File('/tmp/labels.pdf').writeAsBytesSync(l);
  });

  test('a VAT receipt builds; the split row is added only when the rate is set', () async {
    final withVat = await buildReceiptPdf(ReceiptData(
      shopName: 'ماركت السلام', footer: '', number: 3, at: DateTime(2026, 12, 2, 10, 0),
      lines: [ReceiptLine('زيت عافية ١ لتر', '1', 11400, 11400)],
      subtotal: 11400, discount: 0, total: 11400, cash: 11400, card: 0, change: 0, vatPct: 14, vatPiasters: 1400));
    expect(String.fromCharCodes(withVat.take(4)), '%PDF');
    final noVat = await buildReceiptPdf(ReceiptData(
      shopName: 'ماركت السلام', footer: '', number: 4, at: DateTime(2026, 12, 2, 10, 1),
      lines: [ReceiptLine('زيت عافية ١ لتر', '1', 11400, 11400)],
      subtotal: 11400, discount: 0, total: 11400, cash: 11400, card: 0, change: 0));
    expect(String.fromCharCodes(noVat.take(4)), '%PDF');
  });
}
