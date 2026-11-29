import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'money.dart';

class ReceiptLine {
  ReceiptLine(this.name, this.qty, this.unit, this.total);
  final String name, qty;
  final int unit, total;
}

class ReceiptData {
  ReceiptData({required this.shopName, required this.footer, required this.number, required this.at, required this.lines,
      required this.subtotal, required this.discount, required this.total, required this.cash, required this.card, required this.change,
      this.address = '', this.phone = '', this.cashier = '', this.logo, this.paperMm = 80, this.reprint = false, this.isReturn = false, this.refSale, this.reason = ''});
  final String shopName, footer, address, phone, cashier, reason;
  final int number, subtotal, discount, total, cash, card, change, paperMm;
  final DateTime at;
  final List<ReceiptLine> lines;
  final Uint8List? logo;
  final bool reprint, isReturn;
  final int? refSale;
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

/// Thermal roll receipt (80 or 58 mm), Arabic RTL. The page is as tall as the content.
Future<Uint8List> buildReceiptPdf(ReceiptData r) async {
  final th = await _theme();
  final narrow = r.paperMm <= 58;
  final doc = pw.Document(theme: th);
  final base = narrow ? PdfPageFormat.roll57 : PdfPageFormat.roll80;
  final mm = PdfPageFormat.mm;
  final fs = narrow ? 8.0 : 10.0;
  pw.MemoryImage? logo;
  if (r.logo != null) { try { logo = pw.MemoryImage(r.logo!); } catch (_) {} }
  doc.addPage(pw.Page(
    pageFormat: base.copyWith(marginLeft: (narrow ? 2 : 3) * mm, marginRight: (narrow ? 2 : 3) * mm, marginTop: 3 * mm, marginBottom: 8 * mm),
    textDirection: pw.TextDirection.rtl,
    theme: th.copyWith(defaultTextStyle: th.defaultTextStyle.copyWith(fontSize: fs)),
    build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      if (logo != null) pw.Center(child: pw.Image(logo, height: narrow ? 40 : 56)),
      pw.Center(child: pw.Text(r.shopName, style: pw.TextStyle(fontSize: fs + 5, fontWeight: pw.FontWeight.bold), textDirection: pw.TextDirection.rtl)),
      if (r.address.isNotEmpty) pw.Center(child: pw.Text(r.address, textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.center)),
      if (r.phone.isNotEmpty) pw.Center(child: pw.Text(r.phone, textDirection: pw.TextDirection.ltr)),
      pw.SizedBox(height: 4),
      if (r.reprint) pw.Center(child: pw.Text('نسخة', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: fs + 2), textDirection: pw.TextDirection.rtl)),
      pw.Center(child: pw.Text(r.isReturn ? 'إيصال مرتجع' : 'فاتورة بيع', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: fs + 1), textDirection: pw.TextDirection.rtl)),
      _row(r.isReturn ? 'مرتجع رقم' : 'فاتورة رقم', '${r.number}'),
      if (r.isReturn && r.refSale != null) _row('عن فاتورة رقم', '${r.refSale}'),
      _row('التاريخ', '${r.at.year}-${_two(r.at.month)}-${_two(r.at.day)} ${_two(r.at.hour)}:${_two(r.at.minute)}'),
      if (r.cashier.isNotEmpty) pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [pw.Text('الكاشير', textDirection: pw.TextDirection.rtl), pw.Text(r.cashier, textDirection: pw.TextDirection.rtl)]),
      if (r.isReturn && r.reason.isNotEmpty) pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [pw.Text('السبب', textDirection: pw.TextDirection.rtl), pw.Text(r.reason, textDirection: pw.TextDirection.rtl)]),
      pw.Divider(),
      for (final l in r.lines) ...[
        pw.Text(l.name, textDirection: pw.TextDirection.rtl),
        _row('${l.qty} × ${fmtMoney(l.unit)}', fmtMoney(l.total), aLtr: true),
      ],
      pw.Divider(),
      if (!r.isReturn && r.discount > 0) _row('خصم', fmtMoney(r.discount)),
      _row(r.isReturn ? 'المرتجع للعميل' : 'الإجمالي', fmtMoney(r.total), bold: true),
      if (r.cash > 0) _row(r.isReturn ? 'رُدّ نقدي' : 'نقدي', fmtMoney(r.cash)),
      if (r.card > 0) _row(r.isReturn ? 'رُدّ على الكارت' : 'كارت', fmtMoney(r.card)),
      if (r.change > 0) _row('الباقي', fmtMoney(r.change)),
      pw.SizedBox(height: 6),
      if (!r.isReturn) pw.Center(child: pw.SizedBox(height: narrow ? 28 : 36, width: narrow ? 130 : 170, child: pw.BarcodeWidget(barcode: pw.Barcode.code128(), data: 'S${r.number}', drawText: false))),
      if (!r.isReturn) pw.Center(child: pw.Text('S${r.number}', textDirection: pw.TextDirection.ltr, style: const pw.TextStyle(fontSize: 7))),
      pw.SizedBox(height: 4),
      pw.Center(child: pw.Text(r.footer, textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.center)),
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

/// Cashier login card: name and a Code128 barcode (credit-card size, 85.6 x 54 mm).
Future<Uint8List> buildCardPdf(String shop, String name, String code) async {
  final doc = pw.Document(theme: await _theme());
  const fmt = PdfPageFormat(85.6 * PdfPageFormat.mm, 54 * PdfPageFormat.mm, marginAll: 5 * PdfPageFormat.mm);
  doc.addPage(pw.Page(
    pageFormat: fmt,
    textDirection: pw.TextDirection.rtl,
    build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.Text(shop, textAlign: pw.TextAlign.center, textDirection: pw.TextDirection.rtl, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
      pw.Text('كارت دخول: $name', textAlign: pw.TextAlign.center, textDirection: pw.TextDirection.rtl, style: const pw.TextStyle(fontSize: 11)),
      pw.SizedBox(height: 4),
      pw.Expanded(child: pw.BarcodeWidget(barcode: pw.Barcode.code128(), data: code, drawText: false)),
      pw.Text(code, textAlign: pw.TextAlign.center, textDirection: pw.TextDirection.ltr, style: const pw.TextStyle(fontSize: 9)),
    ]),
  ));
  return doc.save();
}

/// A report table on A4 (logo, shop name, title, period, table). Wide columns share the width equally.
Future<Uint8List> buildTablePdf({required String shop, Uint8List? logo, required String title, required String period, required List<String> headers, required List<List<String>> rows, List<String>? totals}) async {
  final doc = pw.Document(theme: await _theme());
  pw.MemoryImage? img;
  if (logo != null) { try { img = pw.MemoryImage(logo); } catch (_) {} }
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    textDirection: pw.TextDirection.rtl,
    margin: const pw.EdgeInsets.all(28),
    header: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.Row(children: [if (img != null) pw.Image(img, height: 40), pw.SizedBox(width: 10), pw.Expanded(child: pw.Text(shop, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)))]),
      pw.SizedBox(height: 4),
      pw.Text('$title - $period', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 8),
    ]),
    build: (_) => [
      pw.TableHelper.fromTextArray(
        headers: headers, data: [...rows, if (totals != null) totals],
        cellStyle: const pw.TextStyle(fontSize: 9), headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300), cellAlignment: pw.Alignment.center,
        border: pw.TableBorder.all(color: PdfColors.grey500, width: 0.4),
      ),
    ],
  ));
  return doc.save();
}
