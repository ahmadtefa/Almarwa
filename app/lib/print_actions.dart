import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'printing_pdf.dart';

/// Printing choices for this PC (each cashier PC has its own printer).
class PrintPrefs {
  PrintPrefs({this.autoPrint = true, this.printerUrl, this.printerName, this.paperMm = 80, this.copies = 1});
  bool autoPrint;
  String? printerUrl, printerName;
  int paperMm, copies;

  static Future<PrintPrefs> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      return PrintPrefs(
        autoPrint: p.getBool('autoPrint') ?? true, printerUrl: p.getString('printerUrl'), printerName: p.getString('printerName'),
        paperMm: (p.getInt('paperMm') ?? 80) == 58 ? 58 : 80, copies: (p.getInt('copies') ?? 1).clamp(1, 5));
    } catch (_) {
      return PrintPrefs();
    }
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('autoPrint', autoPrint);
    if (printerUrl == null) { await p.remove('printerUrl'); await p.remove('printerName'); } else { await p.setString('printerUrl', printerUrl!); await p.setString('printerName', printerName ?? ''); }
    await p.setInt('paperMm', paperMm);
    await p.setInt('copies', copies);
  }
}

/// Sends a receipt PDF: straight to the chosen printer (no dialog) when one is set, else the print dialog.
Future<void> sendPdf(String name, Uint8List pdf, PrintPrefs pp, {bool silent = true}) async {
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
    cash: r.cash, card: r.card, change: r.change, address: r.address, phone: r.phone, cashier: r.cashier, logo: r.logo, paperMm: pp.paperMm,
    reprint: r.reprint, isReturn: r.isReturn, refSale: r.refSale, reason: r.reason);
  await sendPdf('${r.isReturn ? 'return' : 'receipt'}-${r.number}', await buildReceiptPdf(data), pp, silent: silent);
}

Future<void> printLabels(List<LabelItem> items) async =>
    Printing.layoutPdf(name: 'labels', onLayout: (_) => buildLabelsPdf(items));

Future<void> printCard(String shop, String name, String code) async =>
    Printing.layoutPdf(name: 'card-$name', onLayout: (_) => buildCardPdf(shop, name, code));

Uint8List? decodeLogo(String? b64) {
  if (b64 == null || b64.isEmpty) return null;
  try { return base64Decode(b64); } catch (_) { return null; }
}
