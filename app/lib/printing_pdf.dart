import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'money.dart';

class ReceiptLine {
  ReceiptLine(this.name, this.qty, this.unit, this.total);
  final String name;
  final int qty, unit, total;
}

class ReceiptData {
  ReceiptData({required this.shopName, required this.footer, required this.number, required this.at, required this.lines,
      required this.subtotal, required this.discount, required this.total, required this.cash, required this.card, required this.change});
  final String shopName, footer;
  final int number, subtotal, discount, total, cash, card, change;
  final DateTime at;
  final List<ReceiptLine> lines;
}

Future<pw.ThemeData> _theme() async {
  final reg = pw.Font.ttf(await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'));
  final latin = pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'));
  final latinBold = pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
  // Arabic font first, Latin font as fallback for digits-adjacent symbols (x, -, :) and barcode text
  return pw.ThemeData.withFont(base: reg, bold: bold, fontFallback: [latin, latinBold]);
}

pw.Widget _row(String a, String b, {bool bold = false, bool aLtr = false}) => pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
      pw.Text(a, textDirection: aLtr ? pw.TextDirection.ltr : pw.TextDirection.rtl, style: bold ? pw.TextStyle(fontWeight: pw.FontWeight.bold) : null),
      pw.Text(b, textDirection: pw.TextDirection.ltr, style: bold ? pw.TextStyle(fontWeight: pw.FontWeight.bold) : null),
    ]);

String _two(int v) => v.toString().padLeft(2, '0');

/// 80mm thermal roll receipt, Arabic RTL, bundled Noto Naskh Arabic.
Future<Uint8List> buildReceiptPdf(ReceiptData r) async {
  final doc = pw.Document(theme: await _theme());
  doc.addPage(pw.Page(
    pageFormat: PdfPageFormat.roll80.copyWith(marginLeft: 3 * PdfPageFormat.mm, marginRight: 3 * PdfPageFormat.mm, marginTop: 3 * PdfPageFormat.mm, marginBottom: 6 * PdfPageFormat.mm),
    textDirection: pw.TextDirection.rtl,
    build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.Center(child: pw.Text(r.shopName, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold), textDirection: pw.TextDirection.rtl)),
      pw.SizedBox(height: 4),
      _row('فاتورة رقم', '${r.number}'),
      _row('التاريخ', '${r.at.year}-${_two(r.at.month)}-${_two(r.at.day)} ${_two(r.at.hour)}:${_two(r.at.minute)}'),
      pw.Divider(),
      for (final l in r.lines) ...[
        pw.Text(l.name, textDirection: pw.TextDirection.rtl),
        _row('${l.qty} × ${fmtMoney(l.unit)}', fmtMoney(l.total), aLtr: true),
      ],
      pw.Divider(),
      if (r.discount > 0) _row('خصم', fmtMoney(r.discount)),
      _row('الإجمالي', fmtMoney(r.total), bold: true),
      if (r.cash > 0) _row('نقدي', fmtMoney(r.cash)),
      if (r.card > 0) _row('كارت', fmtMoney(r.card)),
      if (r.change > 0) _row('الباقي', fmtMoney(r.change)),
      pw.SizedBox(height: 6),
      pw.Center(child: pw.Text(r.footer, textDirection: pw.TextDirection.rtl)),
    ]),
  ));
  return doc.save();
}

class LabelItem {
  LabelItem(this.name, this.barcode, this.pricePiasters, [this.copies = 1]);
  final String name, barcode;
  final int pricePiasters, copies;
}

/// One 50x30mm label per page (Code128 so any digits/letters scan), repeated per copy.
Future<Uint8List> buildLabelsPdf(List<LabelItem> items) async {
  final doc = pw.Document(theme: await _theme());
  const fmt = PdfPageFormat(50 * PdfPageFormat.mm, 30 * PdfPageFormat.mm, marginAll: 2 * PdfPageFormat.mm);
  for (final it in items) {
    for (var c = 0; c < it.copies; c++) {
      doc.addPage(pw.Page(
        pageFormat: fmt,
        textDirection: pw.TextDirection.rtl,
        build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
          pw.Text(it.name, maxLines: 1, textDirection: pw.TextDirection.rtl, style: const pw.TextStyle(fontSize: 8)),
          pw.Expanded(child: pw.BarcodeWidget(barcode: pw.Barcode.code128(), data: it.barcode, drawText: false)),
          pw.Text(it.barcode, textAlign: pw.TextAlign.center, textDirection: pw.TextDirection.ltr, style: const pw.TextStyle(fontSize: 7)),
          pw.Text(fmtMoney(it.pricePiasters), textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
        ]),
      ));
    }
  }
  return doc.save();
}

/// Internal barcode for items without one: EAN-13 style, prefix 2 (in-store use), id padded, valid check digit.
String internalBarcode(int itemId) {
  final base = '2${itemId.toString().padLeft(11, '0')}';
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    sum += int.parse(base[i]) * (i.isEven ? 1 : 3);
  }
  return '$base${(10 - sum % 10) % 10}';
}
