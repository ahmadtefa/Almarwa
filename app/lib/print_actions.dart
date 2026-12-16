import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'printing_pdf.dart';

/// Printing choices for this PC (each cashier PC has its own printer).
class PrintPrefs {
  PrintPrefs({this.autoPrint = true, this.printerUrl, this.printerName, this.labelPrinterUrl, this.labelPrinterName, this.paperMm = 80, this.paperKind = 'ROLL', this.labelWmm = 50, this.labelHmm = 30, this.copies = 1, this.labelCopies = 12});
  bool autoPrint;
  String? printerUrl, printerName;
  /// Saved label printer: labels go straight to it without a dialog. null = the print dialog.
  String? labelPrinterUrl, labelPrinterName;
  int paperMm, copies;
  /// ROLL (thermal 80/58), A4 or A5.
  String paperKind;
  /// Barcode label size in millimetres.
  int labelWmm, labelHmm;
  /// Last label copies count, prefilled next time so a shelf is not retyped.
  int labelCopies;

  static Future<PrintPrefs> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      return PrintPrefs(
        autoPrint: p.getBool('autoPrint') ?? true, printerUrl: p.getString('printerUrl'), printerName: p.getString('printerName'),
        labelPrinterUrl: p.getString('labelPrinterUrl'), labelPrinterName: p.getString('labelPrinterName'),
        paperMm: (p.getInt('paperMm') ?? 80) == 58 ? 58 : 80, paperKind: p.getString('paperKind') ?? 'ROLL', labelWmm: (p.getInt('labelWmm') ?? 50).clamp(20, 210), labelHmm: (p.getInt('labelHmm') ?? 30).clamp(15, 297), copies: (p.getInt('copies') ?? 1).clamp(1, 5), labelCopies: (p.getInt('labelCopies') ?? 12).clamp(1, 500));
    } catch (_) {
      return PrintPrefs();
    }
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('autoPrint', autoPrint);
    if (printerUrl == null) { await p.remove('printerUrl'); await p.remove('printerName'); } else { await p.setString('printerUrl', printerUrl!); await p.setString('printerName', printerName ?? ''); }
    if (labelPrinterUrl == null) { await p.remove('labelPrinterUrl'); await p.remove('labelPrinterName'); } else { await p.setString('labelPrinterUrl', labelPrinterUrl!); await p.setString('labelPrinterName', labelPrinterName ?? ''); }
    await p.setInt('paperMm', paperMm);
    await p.setString('paperKind', paperKind);
    await p.setInt('labelWmm', labelWmm);
    await p.setInt('labelHmm', labelHmm);
    await p.setInt('copies', copies);
    await p.setInt('labelCopies', labelCopies);
  }
}

/// The automatic print at the end of a sale is skipped on the web.
///
/// A browser prints only from a click the customer made: Chrome opens its print preview from a call with no user
/// gesture, the tab stops answering while that preview is up, and in an app window that is what "the browser closed"
/// looks like. The sale's own dialog keeps a «طباعة الإيصال» button, and that click prints normally.
bool skipAutoPrint({required bool isWeb, required bool silent}) => isWeb && silent;

/// Sends a receipt PDF: straight to the chosen printer (no dialog) when one is set, else the print dialog.
Future<void> sendPdf(String name, Uint8List pdf, PrintPrefs pp, {bool silent = true}) async {
  if (skipAutoPrint(isWeb: kIsWeb, silent: silent)) return;
  final copies = silent ? pp.copies : 1;
  if (silent && !kIsWeb && pp.printerUrl != null) {
    for (var i = 0; i < copies; i++) {
      final ok = await Printing.directPrintPdf(printer: Printer(url: pp.printerUrl!, name: pp.printerName), onLayout: (_) async => pdf, name: name);
      if (!ok) throw StateError('print failed');
    }
  } else {
    await Printing.layoutPdf(name: name, onLayout: (_) async => pdf);
  }
}

Future<void> printReceipt(ReceiptData r, {PrintPrefs? prefs, bool silent = false}) async {
  final pp = prefs ?? await PrintPrefs.load();
  final data = ReceiptData(
    shopName: r.shopName, footer: r.footer, number: r.number, at: r.at, lines: r.lines, subtotal: r.subtotal, discount: r.discount, total: r.total,
    cash: r.cash, card: r.card, change: r.change, address: r.address, phone: r.phone, cashier: r.cashier, logo: r.logo, paperMm: pp.paperMm, paperKind: pp.paperKind,
    reprint: r.reprint, isReturn: r.isReturn, refSale: r.refSale, reason: r.reason);
  await sendPdf('${r.isReturn ? 'return' : 'receipt'}-${r.number}', await buildReceiptPdf(data), pp, silent: silent);
}

Future<void> printLabels(List<LabelItem> items, {PrintPrefs? prefs}) async {
  final pp = prefs ?? await PrintPrefs.load();
  final pdf = await buildLabelsPdf(items, wmm: pp.labelWmm.toDouble(), hmm: pp.labelHmm.toDouble());
  if (!kIsWeb && pp.labelPrinterUrl != null) {
    final ok = await Printing.directPrintPdf(printer: Printer(url: pp.labelPrinterUrl!, name: pp.labelPrinterName), onLayout: (_) async => pdf, name: 'labels');
    if (!ok) throw StateError('print failed');
  } else {
    await Printing.layoutPdf(name: 'labels', onLayout: (_) async => pdf);
  }
}

Future<void> printCard(String shop, String name, String code) async =>
    Printing.layoutPdf(name: 'card-$name', onLayout: (_) => buildCardPdf(shop, name, code));

/// A plain paper sheet (count sheet, shift close): the system print dialog, A4 or A5 as chosen.
Future<void> printSheet(String name, Future<Uint8List> Function() build) => Printing.layoutPdf(name: name, onLayout: (_) => build());

Uint8List? decodeLogo(String? b64) {
  if (b64 == null || b64.isEmpty) return null;
  try { return base64Decode(b64); } catch (_) { return null; }
}


/// Optional look-first preview: the same PDF the printer gets, at the chosen paper size. Never in the way of printing.
Future<void> showPdfPreview(BuildContext context, String name, Future<Uint8List> Function() build) async {
  await showDialog(context: context, builder: (ctx) => Dialog(
    insetPadding: const EdgeInsets.all(16),
    child: SizedBox(width: 720, height: 640, child: PdfPreview(
      build: (_) async => build(),
      pdfFileName: name,
      canChangePageFormat: false, canChangeOrientation: false, canDebug: false,
      allowPrinting: true, allowSharing: false,
      loadingWidget: const Center(child: CircularProgressIndicator()),
    )),
  ));
}
