import '../shop_brand.dart';
import '../scroll_area.dart';
import 'dart:convert';
import 'dart:io' show File;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../api.dart';
import '../money.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';
import 'ui.dart';

String dayText(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// One report table: headers, text rows, optional totals row.
class ReportTable {
  ReportTable(this.title, this.headers, this.rows, {this.totals, this.notes = const []});
  final String title;
  final List<String> headers;
  final List<List<String>> rows;
  final List<String>? totals;
  final List<String> notes;
}

String csvOf(ReportTable t) {
  String q(String v) => '"${v.replaceAll('"', '""')}"';
  final lines = [t.headers.map(q).join(','), for (final r in t.rows) r.map(q).join(','), if (t.totals != null) t.totals!.map(q).join(',')];
  return '\uFEFF${lines.join('\r\n')}\r\n'; // BOM so Excel reads Arabic
}

String _m(dynamic v) => fmtMoney((v as num).toInt());
String _q(dynamic w, dynamic v) => fmtQty(w == true, (v as num).toInt());
String _dt(dynamic v) { final d = DateTime.tryParse('$v')?.toLocal(); return d == null ? '-' : '${dayText(d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}'; }

/// Turns a server report (by tab) into a table. Separate from the widget so it is unit-tested.
ReportTable tableFor(String tab, Map<String, dynamic> d) {
  final rows = ((d['rows'] ?? d['low'] ?? []) as List).cast<Map<String, dynamic>>();
  switch (tab) {
    case 'day':
      final t = d['totals'] as Map<String, dynamic>;
      return ReportTable('المبيعات حسب اليوم', ['اليوم', 'الفواتير', 'المبيعات', 'نقدي', 'كارت', 'الخصومات', 'المرتجع', 'الصافي', 'الربح', 'المصروفات', 'الربح بعد المصروفات'], [
        for (final r in rows) [r['day'], '${r['count']}', _m(r['grossPiasters']), _m(r['cashPiasters']), _m(r['cardPiasters']), _m(r['discountPiasters']), _m(r['returnsPiasters']), _m(r['netPiasters']), _m(r['profitPiasters']), _m(r['expensesPiasters'] ?? 0), _m(r['profitAfterExpensesPiasters'] ?? r['profitPiasters'])],
      ], totals: ['الإجمالي', '${t['count']}', _m(t['grossPiasters']), _m(t['cashPiasters']), _m(t['cardPiasters']), _m(t['discountPiasters']), _m(t['returnsPiasters']), _m(t['netPiasters']), _m(t['profitPiasters']), _m(t['expensesPiasters'] ?? 0), _m(t['profitAfterExpensesPiasters'] ?? t['profitPiasters'])]);
    case 'item':
      return ReportTable('المبيعات حسب الصنف', ['الصنف', 'الكمية', 'القيمة', 'الربح', 'المرتجع (كمية)', 'المرتجع (قيمة)'], [
        for (final r in rows) [r['name'], _q(r['isWeight'], r['qty']), _m(r['totalPiasters']), _m(r['profitPiasters']), _q(r['isWeight'], r['returnedQty']), _m(r['returnedPiasters'])],
      ]);
    case 'cashier':
      return ReportTable('المبيعات حسب الكاشير', ['الكاشير', 'الفواتير', 'المبيعات', 'مرتجعات (عدد)', 'مرتجعات (قيمة)'], [
        for (final r in rows) [r['name'], '${r['count']}', _m(r['totalPiasters']), '${r['returnsCount']}', _m(r['returnsPiasters'])],
      ]);
    case 'shifts':
      return ReportTable('الورديات', ['رقم', 'الكاشير', 'فتح', 'قفل', 'الفكة', 'المبيعات', 'المتوقع', 'المعدود', 'الفرق'], [
        for (final r in rows) ['${r['id']}', r['cashier'], _dt(r['openedAt']), r['closedAt'] == null ? 'مفتوحة' : _dt(r['closedAt']), _m(r['floatPiasters']), _m(r['salesPiasters']),
          r['expectedPiasters'] == null ? '-' : _m(r['expectedPiasters']), r['countedPiasters'] == null ? '-' : _m(r['countedPiasters']), r['differencePiasters'] == null ? '-' : _m(r['differencePiasters'])],
      ]);
    case 'returns':
      final by = (d['byReason'] as Map<String, dynamic>? ?? {}).entries.map((e) => '${e.key}: ${e.value['count']} (${_m(e.value['totalPiasters'])})').toList();
      return ReportTable('المرتجعات', ['رقم', 'الفاتورة', 'الوقت', 'الكاشير', 'وافق', 'السبب', 'تالف', 'المبلغ', 'نقدي', 'كارت'], [
        for (final r in rows) ['${r['returnNumber']}', '${r['saleNumber']}', _dt(r['at']), r['cashier'], r['approvedBy'] ?? '-', r['reason'], r['damaged'] == true ? 'نعم' : '-', _m(r['totalPiasters']), _m(r['cashPiasters']), _m(r['cardPiasters'])],
      ], totals: ['الإجمالي', '', '', '', '', '', '', _m(d['totalPiasters'] ?? 0), '', ''], notes: by);
    case 'stock':
      return ReportTable('المخزون والنواقص', ['الصنف', 'الرصيد', 'الحد الأدنى'], [
        for (final r in ((d['low'] ?? []) as List).cast<Map<String, dynamic>>()) ['${r['name']}', _q(r['unitType'] == 'WEIGHT', r['stock']), _q(r['unitType'] == 'WEIGHT', r['minStock'])],
      ], notes: ['عدد الأصناف: ${d['itemCount']}', 'قيمة المخزن بالتكلفة: ${_m(d['stockValueAtCostPiasters'] ?? 0)}', 'الأصناف دي وصلت للحد الأدنى أو أقل:']);
  }
  return ReportTable('', [], []);
}

const _tabs = [('day', 'حسب اليوم'), ('item', 'حسب الصنف'), ('cashier', 'حسب الكاشير'), ('shifts', 'الورديات'), ('returns', 'المرتجعات'), ('stock', 'المخزون والنواقص')];

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, required this.api});
  final Api api;
  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  DateTime from = DateTime.now(), to = DateTime.now();
  String tab = 'day';
  Map<String, dynamic>? data;
  bool busy = false;
  String shopName = '';
  String? logo;

  @override
  void initState() {
    super.initState();
    _load();
    widget.api.get('/settings').then((s) { if (mounted && s is Map) setState(() => shopName = '${s['shopName']}'); }).catchError((_) {});
    widget.api.get('/settings/logo').then((s) { if (mounted && s is Map) logo = s['data'] as String?; }).catchError((_) {});
  }

  Future<void> _load() async {
    setState(() => busy = true);
    final path = tab == 'stock' ? '/reports/stock' : '/reports/${tab == 'day' ? 'by-day' : tab == 'item' ? 'by-item' : tab == 'cashier' ? 'by-cashier' : tab}?from=${dayText(from)}&to=${dayText(to)}';
    final r = await guard(context, () => widget.api.get(path));
    if (mounted) setState(() { data = r as Map<String, dynamic>?; busy = false; });
  }

  void _preset(DateTime a, DateTime b) { setState(() { from = a; to = b; }); _load(); }

  Future<void> _pick(bool isFrom) async {
    final d = await showDatePicker(context: context, initialDate: isFrom ? from : to, firstDate: DateTime(2020), lastDate: DateTime.now().add(const Duration(days: 1)));
    if (d == null) return;
    setState(() { if (isFrom) { from = d; if (to.isBefore(d)) to = d; } else { to = d; if (from.isAfter(d)) from = d; } });
    _load();
  }

  String get period => tab == 'stock' ? 'الآن' : 'من ${dayText(from)} إلى ${dayText(to)}';

  Future<void> _csv(ReportTable t) async {
    try {
      final bytes = utf8.encode(csvOf(t));
      final path = await FilePicker.platform.saveFile(dialogTitle: 'حفظ التقرير', fileName: 'تقرير-${dayText(from)}-${dayText(to)}.csv', bytes: kIsWeb ? bytes : null, type: FileType.custom, allowedExtensions: ['csv']);
      if (path != null && !kIsWeb) await File(path).writeAsBytes(bytes);
      if (path != null && mounted) toast(context, 'اتحفظ التقرير. افتحه بالإكسل.');
    } catch (_) {
      if (mounted) toast(context, 'تعذر حفظ الملف. اختار مكان تاني وجرّب تاني.', error: true);
    }
  }

  Future<void> _print(ReportTable t) async {
    try {
      final pdf = await buildTablePdf(shop: shopName, logo: decodeLogo(logo), title: t.title, period: period, headers: t.headers, rows: t.rows, totals: t.totals);
      await Printing.layoutPdf(name: 'report', onLayout: (_) async => pdf);
    } catch (_) {
      if (mounted) toast(context, 'تعذرت الطباعة. تأكد من الطابعة وجرّب تاني.', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = data == null ? null : tableFor(tab, data!);
    final now = DateTime.now(), today = DateTime(now.year, now.month, now.day);
    return Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        OutlinedButton.icon(key: const Key('fromBtn'), onPressed: () => _pick(true), icon: const Icon(Icons.event), label: Text('من ${dayText(from)}')),
        OutlinedButton.icon(key: const Key('toBtn'), onPressed: () => _pick(false), icon: const Icon(Icons.event), label: Text('إلى ${dayText(to)}')),
        ActionChip(key: const Key('pToday'), label: const Text('النهارده'), onPressed: () => _preset(today, today)),
        ActionChip(label: const Text('إمبارح'), onPressed: () => _preset(today.subtract(const Duration(days: 1)), today.subtract(const Duration(days: 1)))),
        ActionChip(label: const Text('آخر 7 أيام'), onPressed: () => _preset(today.subtract(const Duration(days: 6)), today)),
        ActionChip(label: const Text('الشهر ده'), onPressed: () => _preset(DateTime(now.year, now.month, 1), today)),
        ActionChip(label: const Text('الشهر اللي فات'), onPressed: () => _preset(DateTime(now.year, now.month - 1, 1), DateTime(now.year, now.month, 0))),
        if (t != null) ...[
          OutlinedButton.icon(key: const Key('exportCsv'), onPressed: () => _csv(t), icon: const Icon(Icons.table_view), label: const Text('تصدير إكسل')),
          OutlinedButton.icon(key: const Key('printReport'), onPressed: () => _print(t), icon: const Icon(Icons.print), label: const Text('طباعة')),
        ],
      ]),
      const SizedBox(height: 8),
      Padding(padding: const EdgeInsets.only(top: 8), child: Align(alignment: AlignmentDirectional.centerStart, child: ShopBrand(api: widget.api, logoHeight: 36))),
      SingleChildScrollView(scrollDirection: Axis.horizontal, child: SegmentedButton<String>(
        showSelectedIcon: false,
        segments: [for (final x in _tabs) ButtonSegment(value: x.$1, label: Text(x.$2))],
        selected: {tab}, onSelectionChanged: (v) { setState(() { tab = v.first; data = null; }); _load(); },
      )),
      const SizedBox(height: 8),
      Expanded(child: busy || t == null ? const Center(child: CircularProgressIndicator()) : _view(t)),
    ]));
  }

  Widget _view(ReportTable t) {
    if (t.rows.isEmpty && t.totals == null && t.notes.isEmpty) return const Center(child: Text('مفيش بيانات في الفترة دي. غيّر التاريخ.', key: Key('emptyReport')));
    return SingleChildScrollView(child: HScroll(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final n in t.notes) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text(n)),
      DataTable(
        key: const Key('reportTable'),
        columns: [for (final h in t.headers) DataColumn(label: Text(h, style: const TextStyle(fontWeight: FontWeight.bold)))],
        rows: [
          for (final r in t.rows) DataRow(cells: [for (final c in r) DataCell(Text(c))]),
          if (t.totals != null) DataRow(color: WidgetStatePropertyAll(Theme.of(context).colorScheme.primaryContainer), cells: [for (final c in t.totals!) DataCell(Text(c, style: const TextStyle(fontWeight: FontWeight.bold)))]),
        ],
      ),
    ])));
  }
}
