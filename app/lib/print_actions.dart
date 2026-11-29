import 'package:printing/printing.dart';
import 'printing_pdf.dart';

Future<void> printReceipt(ReceiptData r) async =>
    Printing.layoutPdf(name: 'receipt-${r.number}', onLayout: (_) => buildReceiptPdf(r));

Future<void> printLabels(List<LabelItem> items) async =>
    Printing.layoutPdf(name: 'labels', onLayout: (_) => buildLabelsPdf(items));
