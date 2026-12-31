import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'money.dart';

class ReceiptLine {
  ReceiptLine(this.name, this.qty, this.unit, this.total, {this.code = ''});
  final String name, qty, code;
  final int unit, total;
}

class ReceiptData {
  ReceiptData({required this.shopName, required this.footer, required this.number, required this.at, required this.lines,
      required this.subtotal, required this.discount, required this.total, required this.cash, required this.card, required this.change,
      this.address = '', this.phone = '', this.cashier = '', this.logo, this.paperMm = 80, this.paperKind = 'ROLL', this.reprint = false, this.isReturn = false, this.refSale, this.reason = '', this.vatPct = 0, this.vatPiasters = 0,
      this.wallet = 0, this.instapay = 0});
  final String shopName, footer, address, phone, cashier, reason;
  final int number, subtotal, discount, total, cash, card, change, paperMm;
  /// محفظة وإنستاباي: زي الكارت، مابيدخلوش الدرج
  final int wallet, instapay;
  /// ROLL (80/58 mm thermal), A4 or A5.
  final String paperKind;
  final DateTime at;
  final List<ReceiptLine> lines;
  final Uint8List? logo;
  final bool reprint, isReturn;
  final int? refSale;
  /// VAT snapshot at sale time: the total is tax-inclusive and the receipt shows the split (0 = not registered).
  final int vatPct, vatPiasters;
}

Future<pw.ThemeData> _theme() async {
  final reg = pw.Font.ttf(await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'));
  final latin = pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'));
  final latinBold = pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
  // Arabic font first, Latin font as fallback for digits-adjacent symbols (x, -, :) and barcode text
  return pw.ThemeData.withFont(base: reg, bold: bold, fontFallback: [latin, latinBold]);
}

/// نفس خطوط وثيم كل ورقة بيطبعها البرنامج: أي شاشة بتبني PDF بتاخد الثيم من هنا.
Future<pw.ThemeData> pdfTheme() => _theme();

pw.Widget _row(String a, String b, {bool bold = false, bool aLtr = false}) => pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
      pw.Text(a, textDirection: aLtr ? pw.TextDirection.ltr : pw.TextDirection.rtl, style: bold ? pw.TextStyle(fontWeight: pw.FontWeight.bold) : null),
      pw.Text(b, textDirection: pw.TextDirection.ltr, style: bold ? pw.TextStyle(fontWeight: pw.FontWeight.bold) : null),
    ]);

String _two(int v) => v.toString().padLeft(2, '0');

/// Thermal roll receipt (80 or 58 mm), Arabic RTL. The page is as tall as the content.
Future<Uint8List> buildReceiptPdf(ReceiptData r) async {
  final th = await _theme();
  final sheet = r.paperKind == 'A4' || r.paperKind == 'A5';
  final narrow = !sheet && r.paperMm <= 58;
  final doc = pw.Document(theme: th);
  final mm = PdfPageFormat.mm;
  final base = r.paperKind == 'A4' ? PdfPageFormat.a4 : r.paperKind == 'A5' ? PdfPageFormat.a5 : narrow ? PdfPageFormat.roll57 : PdfPageFormat.roll80;
  final fs = sheet ? (r.paperKind == 'A4' ? 12.0 : 10.5) : narrow ? 8.0 : 10.0;
  pw.MemoryImage? logo;
  if (r.logo != null) { try { logo = pw.MemoryImage(r.logo!); } catch (_) {} }
  doc.addPage(pw.Page(
    pageFormat: base.copyWith(marginLeft: (sheet ? 12 : narrow ? 2 : 3) * mm, marginRight: (sheet ? 12 : narrow ? 2 : 3) * mm, marginTop: (sheet ? 10 : 3) * mm, marginBottom: (sheet ? 12 : 8) * mm),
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
      _row(r.isReturn ? 'مرتجع رقم' : 'فاتورة رقم', fmtInvNo(r.number)),
      if (r.isReturn && r.refSale != null) _row('عن فاتورة رقم', fmtInvNo(r.refSale!)),
      _row('التاريخ', '${r.at.year}-${_two(r.at.month)}-${_two(r.at.day)} ${_two(r.at.hour)}:${_two(r.at.minute)}'),
      if (r.cashier.isNotEmpty) pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [pw.Text('الكاشير', textDirection: pw.TextDirection.rtl), pw.Text(r.cashier, textDirection: pw.TextDirection.rtl)]),
      if (r.isReturn && r.reason.isNotEmpty) pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [pw.Text('السبب', textDirection: pw.TextDirection.rtl), pw.Text(r.reason, textDirection: pw.TextDirection.rtl)]),
      pw.Divider(),
      for (final l in r.lines) ...[
        pw.Text(l.name, textDirection: pw.TextDirection.rtl),
        if (l.code.isNotEmpty) pw.Text(l.code, textDirection: pw.TextDirection.ltr, style: pw.TextStyle(fontSize: fs - 2, color: PdfColors.grey700)),
        _row('${l.qty} × ${fmtMoney(l.unit)}', fmtMoney(l.total), aLtr: true),
      ],
      pw.Divider(),
      if (!r.isReturn && r.discount > 0) _row('خصم', fmtMoney(r.discount)),
      _row(r.isReturn ? 'المرتجع للعميل' : 'الإجمالي', fmtMoney(r.total), bold: true),
      if (!r.isReturn && r.vatPct > 0) _row('منها ض.ق.م ${r.vatPct}٪ (الأسعار شاملة)', fmtMoney(r.vatPiasters)),
      if (r.cash > 0) _row(r.isReturn ? 'رُدّ نقدي' : 'نقدي', fmtMoney(r.cash)),
      if (r.card > 0) _row(r.isReturn ? 'رُدّ على الكارت' : 'كارت', fmtMoney(r.card)),
      if (r.wallet > 0) _row(r.isReturn ? 'رُدّ على المحفظة' : 'محفظة', fmtMoney(r.wallet)),
      if (r.instapay > 0) _row(r.isReturn ? 'رُدّ إنستاباي' : 'إنستاباي', fmtMoney(r.instapay)),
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
Future<Uint8List> buildLabelsPdf(List<LabelItem> items, {double wmm = 50, double hmm = 30}) async {
  final doc = pw.Document(theme: await _theme());
  // the page is exactly the label size he chose; text scales with the label so nothing overflows
  final fmt = PdfPageFormat(wmm * PdfPageFormat.mm, hmm * PdfPageFormat.mm, marginAll: (hmm * 0.07).clamp(1.0, 3.0) * PdfPageFormat.mm);
  final nameFs = (hmm * 0.24).clamp(5.5, 14.0), codeFs = (hmm * 0.18).clamp(4.5, 11.0), priceFs = (hmm * 0.33).clamp(7.0, 20.0);
  for (final it in items) {
    for (var c = 0; c < it.copies; c++) {
      doc.addPage(pw.Page(
        pageFormat: fmt,
        textDirection: pw.TextDirection.rtl,
        build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
          pw.Text(it.name, maxLines: 1, textDirection: pw.TextDirection.rtl, style: pw.TextStyle(fontSize: nameFs)),
          pw.Expanded(child: pw.BarcodeWidget(barcode: pw.Barcode.code128(), data: it.barcode, drawText: false)),
          pw.Text(it.barcode, textAlign: pw.TextAlign.center, textDirection: pw.TextDirection.ltr, style: pw.TextStyle(fontSize: codeFs)),
          pw.Text(fmtMoney(it.pricePiasters), textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: priceFs, fontWeight: pw.FontWeight.bold)),
        ]),
      ));
    }
  }
  return doc.save();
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
Future<Uint8List> buildTablePdf({required String shop, Uint8List? logo, required String title, required String period, required List<String> headers, required List<List<String>> rows, List<String>? totals, String paperKind = 'A4'}) async {
  final doc = pw.Document(theme: await _theme());
  pw.MemoryImage? img;
  if (logo != null) { try { img = pw.MemoryImage(logo); } catch (_) {} }
  doc.addPage(pw.MultiPage(
    pageFormat: paperKind == 'A5' ? PdfPageFormat.a5 : PdfPageFormat.a4,
    textDirection: pw.TextDirection.rtl,
    margin: const pw.EdgeInsets.all(28),
    header: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.Row(children: [if (img != null) pw.Image(img, height: 40), pw.SizedBox(width: 10), pw.Expanded(child: pw.Text(shop, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)))]),
      pw.SizedBox(height: 4),
      pw.Text('$title - $period', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 8),
    ]),
    build: (_) => [
      // the total is the first data row and wears the header's grey+bold (headerCount 2), and repeats at the bottom
      pw.TableHelper.fromTextArray(
        headers: headers, data: [if (totals != null) totals, ...rows, if (totals != null) totals],
        headerCount: totals != null ? 2 : 1,
        cellStyle: const pw.TextStyle(fontSize: 9), headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300), cellAlignment: pw.Alignment.center,
        border: pw.TableBorder.all(color: PdfColors.grey500, width: 0.4),
      ),
    ],
  ));
  return doc.save();
}

/// كشف حساب عميل أو مورد على ورق: اسم المحل، اسم الطرف وتليفونه، المدة، رصيد أول المدة، الحركات بالرصيد
/// الجاري، ورصيد آخر المدة. الأرقام هي اللي على الشاشة بالظبط، بتتطبع مش بتتحسب تاني.
Future<Uint8List> buildStatementPdf({
  required String shop, Uint8List? logo, required String title, required String partyName, String phone = '',
  required String period, required int openingPiasters, required List<List<String>> rows, required int closingPiasters,
  String paperKind = 'A4',
}) async {
  final doc = pw.Document(theme: await _theme());
  pw.MemoryImage? img;
  if (logo != null) { try { img = pw.MemoryImage(logo); } catch (_) {} }
  pw.Widget line(String label, int value, {bool bold = false}) => pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        pw.Text(label, style: pw.TextStyle(fontSize: bold ? 12 : 11, fontWeight: bold ? pw.FontWeight.bold : null)),
        pw.Text(fmtMoney(value), textDirection: pw.TextDirection.ltr,
          style: pw.TextStyle(fontSize: bold ? 12 : 11, fontWeight: bold ? pw.FontWeight.bold : null)),
      ]);
  doc.addPage(pw.MultiPage(
    pageFormat: paperKind == 'A5' ? PdfPageFormat.a5 : PdfPageFormat.a4,
    textDirection: pw.TextDirection.rtl,
    margin: const pw.EdgeInsets.all(28),
    header: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        if (img != null) pw.Image(img, height: 40),
        pw.SizedBox(width: 10),
        pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(shop, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
          pw.Text('$title: $partyName${phone.trim().isEmpty ? '' : '  -  تليفون $phone'}',
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
          pw.Text(period, style: const pw.TextStyle(fontSize: 10)),
        ])),
      ]),
      pw.SizedBox(height: 8),
    ]),
    build: (_) => [
      pw.Container(padding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 6), decoration: const pw.BoxDecoration(color: PdfColors.grey200),
        child: line('رصيد أول المدة', openingPiasters)),
      pw.SizedBox(height: 6),
      pw.TableHelper.fromTextArray(
        headers: const ['التاريخ', 'البيان', 'مدين', 'دائن', 'الرصيد'],
        data: rows, headerCount: 1,
        cellStyle: const pw.TextStyle(fontSize: 9), headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300), cellAlignment: pw.Alignment.center,
        border: pw.TableBorder.all(color: PdfColors.grey500, width: 0.4),
      ),
      pw.SizedBox(height: 8),
      pw.Container(padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 6), decoration: const pw.BoxDecoration(color: PdfColors.grey300),
        child: line('رصيد آخر المدة', closingPiasters, bold: true)),
    ],
  ));
  return doc.save();
}

/// One line of a blind count sheet: the item, its code and its shelf. There is no field for a
/// quantity here, so a stock figure cannot reach the paper by construction, not by care.
class ShelfCountLine {
  const ShelfCountLine({required this.name, this.barcode = '', this.shelf = ''});
  final String name, barcode, shelf;
  /// Takes an item row and keeps exactly these three fields; nothing else is carried over.
  factory ShelfCountLine.of(Map<String, dynamic> i) =>
      ShelfCountLine(name: '${i['name'] ?? ''}', barcode: '${i['barcode'] ?? ''}', shelf: '${i['shelf'] ?? ''}');
}

/// A count sheet must be blind: the paper carries the item, its code, its shelf and an empty
/// counted cell, and no figure the system already knows. The rows are built here so the rule is
/// one function, not a habit on a screen.
List<List<String>> shelfCountRows(List<ShelfCountLine> items) => [
      for (final i in items) [i.name, i.barcode, i.shelf, ''],
    ];

/// The printed shelf count sheet: one row per item, the counted column empty, A4 or A5.
Future<Uint8List> buildShelfCountPdf({required String shop, Uint8List? logo, required String shelfLabel, required List<ShelfCountLine> items, String paperKind = 'A4'}) =>
    buildTablePdf(shop: shop, logo: logo, title: 'ورقة جرد', period: shelfLabel,
      headers: const ['الصنف', 'الكود', 'الرف', 'المعدود'], rows: shelfCountRows(items), paperKind: paperKind);

/// The shift figures on paper: the same numbers the shift screen shows, nothing recalculated.
List<List<String>> shiftRows(Map<String, dynamic> m, {int? countedPiasters, int? differencePiasters}) {
  String money(dynamic v) => fmtMoney((v as num?)?.toInt() ?? 0);
  final rows = <List<String>>[
    ['إجمالي المبيعات (${m['salesCount'] ?? 0} فاتورة)', money(m['salesTotalPiasters'])],
    ['مبيعات نقدي (بعد الباقي للعميل)', money(m['cashSalesPiasters'])],
    ['مبيعات كارت', money(m['cardSalesPiasters'])],
    if (((m['creditSalesPiasters'] as num?) ?? 0) > 0) ['مبيعات آجل', money(m['creditSalesPiasters'])],
    ['الفكة اللي فتحت بيها', money(m['floatPiasters'])],
    if (((m['cashRefundsPiasters'] as num?) ?? 0) > 0) ['مرتجعات نقدي (خارجة من الدرج)', money(-(m['cashRefundsPiasters'] as num).toInt())],
    if (((m['drawerExpensesPiasters'] as num?) ?? 0) > 0) ['مصروفات من الدرج', money(-(m['drawerExpensesPiasters'] as num).toInt())],
    if (((m['drawerPurchasesPiasters'] as num?) ?? 0) > 0) ['مشتريات من الدرج', money(-(m['drawerPurchasesPiasters'] as num).toInt())],
    if (((m['customerSupplierCashPiasters'] as num?) ?? 0) != 0) ['دفعات عملاء وموردين نقدي', money(m['customerSupplierCashPiasters'])],
    ['المفروض يكون في الدرج', money(m['expectedPiasters'])],
    if (countedPiasters != null) ['المعدود', money(countedPiasters)],
    if (differencePiasters != null) [differencePiasters == 0 ? 'الفرق (مظبوط)' : differencePiasters > 0 ? 'الفرق (زيادة)' : 'الفرق (عجز)', money(differencePiasters)],
  ];
  return rows;
}

Future<Uint8List> buildShiftPdf({required String shop, Uint8List? logo, required String period, required Map<String, dynamic> summary, int? countedPiasters, int? differencePiasters, String paperKind = 'A4'}) =>
    buildTablePdf(shop: shop, logo: logo, title: 'ملخص الوردية', period: period,
      headers: const ['البند', 'المبلغ'], rows: shiftRows(summary, countedPiasters: countedPiasters, differencePiasters: differencePiasters), paperKind: paperKind);

/// طلب بضاعة لمورد واحد: الصنف والكمية، من غير أي سعر أو تكلفة.
Future<Uint8List> buildOrderListPdf({required String shop, required String supplier, required String date, required List<List<String>> rows}) async {
  final doc = pw.Document(theme: await _theme());
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a5,
    textDirection: pw.TextDirection.rtl,
    build: (_) => [
      pw.Text('طلب بضاعة من: $supplier', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
      pw.Text('$shop  -  $date'),
      pw.SizedBox(height: 8),
      pw.TableHelper.fromTextArray(headers: ['الصنف', 'الكمية'], data: rows, cellAlignment: pw.Alignment.centerRight, headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
    ],
  ));
  return doc.save();
}

/// محضر الجرد على ورق: نفس أرقام الشاشة، بالدفتري والمعدود والفرق وقيمته.
Future<Uint8List> buildStocktakePdf({required String shop, Uint8List? logo, required String number, required String status,
    required String by, String postedBy = '', required List<Map<String, dynamic>> lines, String paperKind = 'A4'}) {
  String q(dynamic w, dynamic v) => fmtQty(w == 'WEIGHT', (v as num?)?.toInt() ?? 0);
  return buildTablePdf(shop: shop, logo: logo, title: 'محضر جرد رقم $number',
    period: status == 'POSTED' ? 'مرحّل${postedBy.isEmpty ? '' : ' - $postedBy'}' : 'مسودة - $by',
    headers: const ['الصنف', 'الدفتري', 'المعدود', 'الفرق', 'قيمة الفرق'],
    rows: [for (final l in lines) [
      '${l['name']}',
      q(l['unitType'], l['bookQty']),
      q(l['unitType'], l['countedQty']),
      '${(l['diff'] as num) > 0 ? '+' : ''}${q(l['unitType'], l['diff'])}',
      fmtMoney((l['valuePiasters'] as num?)?.toInt() ?? 0),
    ]], paperKind: paperKind);
}
