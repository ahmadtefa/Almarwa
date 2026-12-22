import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'api.dart';
import 'money.dart';
import 'printing_pdf.dart' show pdfTheme;

/// كشف حساب كامل لكل عميل على ورق: صفحة لكل عميل، فيها بياناته (كود/تليفون/عنوان)،
/// فواتيره (رقم، تاريخ، إجمالي، مدفوع، باقي)، الدفعات اللي سددها بتاريخها، والأقساط لو عليه،
/// والإجمالي في آخر الصفحة.
///
/// الأرقام مش محسوبة هنا: بتيجي من السيرفر زي ما الشاشة بتقراها بالظبط، والصفحة بتعرضها بس.
/// الحاجة الوحيدة اللي بتتحسب في الملف هي اللي على الورق فعلاً: صفوف الجداول وترتيبها.

String _paperDay(dynamic at) {
  final d = DateTime.tryParse('${at ?? ''}');
  if (d == null) return '';
  final l = d.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(l.day)}/${two(l.month)}/${l.year}';
}

String _orDash(String v) => v.trim().isEmpty ? '—' : v.trim();

String _methodWord(String m) => m == 'CARD' ? 'كارت' : 'نقدي';

/// حالة القسط بتتقري من تاريخه: مسدد بتاريخه، ولا متأخر لو معاده عدّى، ولا لسه.
String instalmentStatus(Map i, DateTime today) {
  final paid = DateTime.tryParse('${i['paidAt'] ?? ''}');
  if (paid != null) return 'مسدد ${_paperDay(i['paidAt'])}';
  final due = DateTime.tryParse('${i['dueAt'] ?? ''}');
  if (due != null && due.isBefore(DateTime(today.year, today.month, today.day))) return 'متأخر';
  return 'مستحق';
}

/// ترتيب الورق: تسلسل تاريخي، الأقدم الأول. الشاشة بترتّب الأحدث الأول (زي كل قوايم البرنامج)،
/// لكن الكشف المطبوع بيتقري ورا بعضه زي كشف البنك، فالفواتير بتترتب بالتاريخ هنا مش بترتيب السيرفر.
/// الترتيب عرض بس: مفيش رقم بيتغيّر، واللي مش عارف تاريخه بيروح الآخر بالترتيب اللي جه بيه.
List<dynamic> paperOrder(List<dynamic> invoices) {
  int when(dynamic s) => DateTime.tryParse('${s['at'] ?? ''}')?.millisecondsSinceEpoch ?? 0;
  int no(dynamic s) => ((s['number'] as num?) ?? 0).toInt();
  final out = [...invoices];
  out.sort((a, b) {
    final c = when(a).compareTo(when(b));
    return c != 0 ? c : no(a).compareTo(no(b));
  });
  return out;
}

/// صفوف جدول الفواتير: رقم الفاتورة، التاريخ، الإجمالي، المدفوع، الباقي.
List<List<String>> invoiceRows(List<dynamic> invoices) => [
      for (final s in paperOrder(invoices)) [
        fmtInvNo(((s['number'] as num?) ?? 0).toInt()),
        _paperDay(s['at']),
        fmtMoney(((s['totalPiasters'] as num?) ?? 0).toInt()),
        fmtMoney(((s['paidPiasters'] as num?) ?? 0).toInt()),
        fmtMoney(((s['remainingPiasters'] as num?) ?? 0).toInt()),
      ],
    ];

/// صفوف جدول الدفعات: التاريخ، المبلغ، الطريقة، والملاحظة (والدفعة المعكوسة مكتوب عليها).
List<List<String>> paymentRows(List<dynamic> payments) => [
      for (final p in payments) [
        _paperDay(p['at']),
        fmtMoney(((p['amountPiasters'] as num?) ?? 0).toInt()),
        _methodWord('${p['method'] ?? 'CASH'}'),
        [if (p['reversed'] == true) 'معكوسة', if ('${p['note'] ?? ''}'.trim().isNotEmpty) '${p['note']}'.trim()].join(' - '),
      ],
    ];

/// صفوف جدول الأقساط: الفاتورة، رقم القسط، الاستحقاق، المبلغ، الحالة.
List<List<String>> installmentRows(List<dynamic> plans, DateTime today) {
  final out = <List<String>>[];
  // خطط التقسيط بنفس ترتيب الفواتير اللي فوقها: الأقدم فاتورة الأول
  final ordered = [...plans]..sort((a, b) => (((a['saleNumber'] as num?) ?? 0).toInt()).compareTo((((b['saleNumber'] as num?) ?? 0).toInt())));
  for (final plan in ordered) {
    final number = fmtInvNo(((plan['saleNumber'] as num?) ?? 0).toInt());
    for (final i in ((plan['installments'] as List?) ?? const [])) {
      out.add([
        number,
        '${((i['seq'] as num?) ?? 0).toInt()}/${((plan['count'] as num?) ?? 0).toInt()}',
        _paperDay(i['dueAt']),
        fmtMoney(((i['amountPiasters'] as num?) ?? 0).toInt()),
        instalmentStatus(i as Map, today),
      ]);
    }
  }
  return out;
}

/// كشف واحد لكل العملاء في ملف واحد: كل عميل صفحته (أو أكتر لو فواتيره طويلة، والعنوان بيتكرر فوق).
Future<Uint8List> buildCustomerStatementsPdf({
  required String shop,
  Uint8List? logo,
  required String period,
  required List<dynamic> rows,
  String paperKind = 'A4',
}) async {
  final th = await pdfTheme();
  final doc = pw.Document(theme: th);
  pw.MemoryImage? img;
  if (logo != null) {
    try {
      img = pw.MemoryImage(logo);
    } catch (_) {}
  }
  final fmt = paperKind == 'A5' ? PdfPageFormat.a5 : PdfPageFormat.a4;
  final today = DateTime.now();
  const small = pw.TextStyle(fontSize: 9);
  final head = pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold);

  pw.Widget table(List<String> headers, List<List<String>> data) => pw.TableHelper.fromTextArray(
        headers: headers,
        data: data,
        headerCount: 1,
        cellStyle: small,
        headerStyle: head,
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
        cellAlignment: pw.Alignment.center,
        border: pw.TableBorder.all(color: PdfColors.grey500, width: 0.4),
      );

  pw.Widget section(String title, int count) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 10, bottom: 4),
        child: pw.Text('$title ($count)', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
      );

  pw.Widget emptyLine(String text) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 4),
        child: pw.Text(text, style: pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
      );

  pw.Widget figure(String label, int piasters) => pw.Expanded(
        child: pw.Container(
          padding: const pw.EdgeInsets.symmetric(vertical: 5, horizontal: 6),
          decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey400, width: 0.4)),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
            pw.Text(label, style: pw.TextStyle(fontSize: 9, color: PdfColors.grey800)),
            pw.SizedBox(height: 2),
            pw.Text(fmtMoney(piasters), textDirection: pw.TextDirection.ltr, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          ]),
        ),
      );

  if (rows.isEmpty) {
    doc.addPage(pw.MultiPage(
      pageFormat: fmt,
      textDirection: pw.TextDirection.rtl,
      margin: const pw.EdgeInsets.all(28),
      build: (_) => [
        pw.Text(shop, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        pw.Text('كشف حساب العملاء', style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        pw.Text('مفيش عملاء في القايمة اللي على الشاشة.', style: const pw.TextStyle(fontSize: 11)),
      ],
    ));
    return doc.save();
  }

  for (final r in rows) {
    final invoices = (r['invoices'] as List?) ?? const [];
    final payments = (r['payments'] as List?) ?? const [];
    final plans = (r['plans'] as List?) ?? const [];
    final code = '${r['code'] ?? ''}', phone = '${r['phone'] ?? ''}', address = '${r['address'] ?? ''}';
    final bought = ((r['boughtPiasters'] as num?) ?? 0).toInt();
    final paid = ((r['paidPiasters'] as num?) ?? 0).toInt();
    final remaining = ((r['remainingPiasters'] as num?) ?? 0).toInt();
    final opening = ((r['openingPiasters'] as num?) ?? 0).toInt();
    final inst = installmentRows(plans, today);

    doc.addPage(pw.MultiPage(
      pageFormat: fmt,
      textDirection: pw.TextDirection.rtl,
      margin: const pw.EdgeInsets.all(28),
      // العنوان بيتكرر على كل صفحة من صفحات العميل: ورقة تانية من غير اسم صاحبها ملهاش لازمة
      header: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          if (img != null) pw.Image(img, height: 40),
          pw.SizedBox(width: 10),
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(shop, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
              pw.Text('كشف حساب عميل: ${r['name']}', style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
              pw.Text('كود ${_orDash(code)}  -  تليفون ${_orDash(phone)}  -  ${_orDash(address)}', style: const pw.TextStyle(fontSize: 10)),
              pw.Text(period, style: pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
            ]),
          ),
        ]),
        pw.SizedBox(height: 8),
      ]),
      build: (_) => [
        pw.Row(children: [
          figure('إجمالي المشتريات', bought),
          pw.SizedBox(width: 4),
          figure('إجمالي المدفوع', paid),
          pw.SizedBox(width: 4),
          figure('المتبقي عليه', remaining),
          if (opening != 0) ...[pw.SizedBox(width: 4), figure('رصيد أول المدة', opening)],
        ]),
        section('فواتيره', invoices.length),
        if (invoices.isEmpty)
          emptyLine('مفيش فواتير على الحساب.')
        else
          table(const ['رقم الفاتورة', 'التاريخ', 'الإجمالي', 'المدفوع', 'الباقي'], invoiceRows(invoices)),
        section('الدفعات اللي سددها', payments.length),
        if (payments.isEmpty)
          emptyLine('مفيش دفعات مسجلة على الحساب.')
        else
          table(const ['التاريخ', 'المبلغ', 'الطريقة', 'ملاحظة'], paymentRows(payments)),
        if (plans.isNotEmpty) ...[
          section('الأقساط', inst.length),
          table(const ['الفاتورة', 'القسط', 'الاستحقاق', 'المبلغ', 'الحالة'], inst),
        ],
        pw.SizedBox(height: 10),
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 8),
          decoration: const pw.BoxDecoration(color: PdfColors.grey300),
          child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
            pw.Text('الإجمالي: مشتريات ${fmtMoney(bought)}  -  مدفوع ${fmtMoney(paid)}', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
            pw.Text('المتبقي عليه ${fmtMoney(remaining)}', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
          ]),
        ),
      ],
    ));
  }
  return doc.save();
}

/// بيجيب كشف الحساب الكامل للعملاء اللي على الشاشة (بترتيبها) ويطلعه ملف واحد.
/// نفس الدالة اللي الشاشة بتستخدمها واللي الإثبات بيستخدمها، عشان اللي بيتشاف هو اللي بيتبعت.
Future<Uint8List> customersStatementPdf({
  required Api api,
  required List<int> ids,
  required String shop,
  Uint8List? logo,
  String paperKind = 'A4',
}) async {
  final r = await api.get('/parties/statements${ids.isEmpty ? '' : '?ids=${ids.join(',')}'}', timeout: const Duration(seconds: 120));
  final rows = r is Map ? ((r['rows'] as List?) ?? const []) : const [];
  return buildCustomerStatementsPdf(
    shop: shop,
    logo: logo,
    period: 'من أول حركة إلى ${_paperDay(DateTime.now().toIso8601String())}',
    rows: rows,
    paperKind: paperKind,
  );
}
