import '../shop_brand.dart';
import '../scroll_area.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../api.dart';
import '../money.dart';
import '../print_actions.dart';
import 'package:url_launcher/url_launcher.dart';
import '../printing_pdf.dart';
import '../exporter.dart';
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
  // the total first (أحمد: يشوفه من غير ما ينزّل)، and once more at the bottom out of habit
  final lines = [t.headers.map(q).join(','), if (t.totals != null) t.totals!.map(q).join(','), for (final r in t.rows) r.map(q).join(','), if (t.totals != null) t.totals!.map(q).join(',')];
  return '\uFEFF${lines.join('\r\n')}\r\n'; // BOM so Excel reads Arabic
}

String _m(dynamic v) => fmtMoney((v as num).toInt());
String _q(dynamic w, dynamic v) => fmtQty(w == true, (v as num).toInt());
String _expDay(dynamic v) { final d = DateTime.tryParse('$v'); return d == null ? '$v' : dayText(d.toLocal()); }
String _dt(dynamic v) { final d = DateTime.tryParse('$v')?.toLocal(); return d == null ? '-' : '${dayText(d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}'; }

/// Turns a server report (by tab) into a table. Separate from the widget so it is unit-tested.
ReportTable tableFor(String tab, Map<String, dynamic> d) {
  final rows = ((d['rows'] ?? d['low'] ?? []) as List).cast<Map<String, dynamic>>();
  switch (tab) {
    case 'day':
      final t = d['totals'] as Map<String, dynamic>;
      return ReportTable('المبيعات حسب اليوم', ['اليوم', 'الفواتير', 'المبيعات', 'منها ض.ق.م', 'منها جملة', 'نقدي', 'كارت', 'الخصومات', 'المرتجع', 'الصافي', 'الربح', 'المصروفات', 'الربح بعد المصروفات', 'محصّل كاش', 'محصّل كارت'], [
        for (final r in rows) [r['day'], '${r['count']}', _m(r['grossPiasters']), _m(r['vatPiasters'] ?? 0), _m(r['wholesalePiasters'] ?? 0), _m(r['cashPiasters']), _m(r['cardPiasters']), _m(r['discountPiasters']), _m(r['returnsPiasters']), _m(r['netPiasters']), _m(r['profitPiasters']), _m(r['expensesPiasters'] ?? 0), _m(r['profitAfterExpensesPiasters'] ?? r['profitPiasters']), _m(r['collectCashPiasters'] ?? 0), _m(r['collectCardPiasters'] ?? 0)],
      ], totals: ['الإجمالي', '${t['count']}', _m(t['grossPiasters']), _m(t['vatPiasters'] ?? 0), _m(t['wholesalePiasters'] ?? 0), _m(t['cashPiasters']), _m(t['cardPiasters']), _m(t['discountPiasters']), _m(t['returnsPiasters']), _m(t['netPiasters']), _m(t['profitPiasters']), _m(t['expensesPiasters'] ?? 0), _m(t['profitAfterExpensesPiasters'] ?? t['profitPiasters']), _m(t['collectCashPiasters'] ?? 0), _m(t['collectCardPiasters'] ?? 0)]);
    case 'item':
      return ReportTable('المبيعات حسب الصنف', ['الصنف', 'الكمية', 'القيمة', 'منها جملة', 'الربح', 'المرتجع (كمية)', 'المرتجع (قيمة)'], [
        for (final r in rows) [r['name'], _q(r['isWeight'], r['qty']), _m(r['totalPiasters']), _m(r['wholesalePiasters'] ?? 0), _m(r['profitPiasters']), _q(r['isWeight'], r['returnedQty']), _m(r['returnedPiasters'])],
      ]);
    case 'cashier':
      return ReportTable('المبيعات حسب الكاشير', ['الكاشير', 'الفواتير', 'المبيعات', 'مرتجعات (عدد)', 'مرتجعات (قيمة)'], [
        for (final r in rows) [r['name'], '${r['count']}', _m(r['totalPiasters']), '${r['returnsCount']}', _m(r['returnsPiasters'])],
      ]);
    case 'close':
      final t = d['totals'] as Map<String, dynamic>;
      final openShifts = (d['openShifts'] as num?)?.toInt() ?? 0;
      return ReportTable('إقفال الكاشير اليومي', ['الكاشير', 'ورديات', 'فواتير', 'المبيعات', 'نقدي', 'كارت', 'آجل', 'مرتجع', 'المتوقع', 'المعدود', 'الفرق'], [
        for (final r in rows) [r['name'], '${r['shifts']}', '${r['count']}', _m(r['salesPiasters']), _m(r['cashPiasters']), _m(r['cardPiasters']), _m(r['creditPiasters']), _m(r['returnsPiasters']),
          '${r['shifts']}' == '0' ? '-' : _m(r['expectedPiasters']), ((r['openShifts'] as num?) ?? 0) > 0 ? 'مفتوحة' : _m(r['countedPiasters']), ((r['openShifts'] as num?) ?? 0) > 0 ? '-' : _m(r['differencePiasters'])],
      ], totals: ['الإجمالي', '${t['shifts']}', '${t['count']}', _m(t['salesPiasters']), _m(t['cashPiasters']), _m(t['cardPiasters']), _m(t['creditPiasters']), _m(t['returnsPiasters']),
          _m(t['expectedPiasters']), _m(t['countedPiasters']), _m(t['differencePiasters'])],
        notes: ['الفرق بالموجب زيادة في الدرج، وبالسالب عجز. الكاشير بيعدّ الدرج من غير ما يشوف المتوقع.',
          if (openShifts > 0) 'فيه $openShifts وردية لسه مفتوحة: المعدود والفرق بيظهروا بعد ما تتقفل.']);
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
    case 'dead':
      return ReportTable('الأصناف الراكدة (مابتباعش في الفترة)', ['الصنف', 'الرصيد', 'الرف'], [
        for (final r in rows) [r['name'], _q(r['unitType'] == 'WEIGHT', r['stock']), '${r['shelf'] ?? '-'}'],
      ]);
    case 'pnl':
      final t = d['totals'] as Map<String, dynamic>;
      final cats = ((d['expensesByCategory'] ?? []) as List).cast<Map<String, dynamic>>();
      return ReportTable('أرباح وخسائر الشهر', ['اليوم', 'الفواتير', 'المبيعات', 'المرتجع', 'الصافي', 'التكلفة', 'مجمل الربح', 'المصروفات', 'صافي الربح'], [
        for (final r in ((d['days'] ?? []) as List).cast<Map<String, dynamic>>()) [
          r['day'], '${r['count']}', _m(r['grossPiasters']), _m(r['returnsPiasters']), _m(r['netPiasters']),
          _m((r['netPiasters'] as num).toInt() - (r['profitPiasters'] as num).toInt()), _m(r['profitPiasters']), _m(r['expensesPiasters'] ?? 0), _m(r['profitAfterExpensesPiasters'])],
      ], totals: ['الإجمالي', '${t['invoices']}', _m(t['grossPiasters']), _m(t['returnsPiasters']), _m(t['netPiasters']), _m(t['cogsPiasters']), _m(t['grossProfitPiasters']), _m(t['expensesPiasters']), _m(t['netProfitPiasters'])],
        notes: ['${d['basis'] ?? ''}', if (cats.isNotEmpty) 'المصروفات بالبند: ${[for (final c in cats) '${c['category']}: ${_m(c['totalPiasters'])}'].join('  |  ')}' else 'مفيش مصروفات في الشهر ده.']);
    case 'expiry':
      String left(dynamic d) {
        final n = (d as num).toInt();
        if (n < 0) return 'انتهى منذ ${-n} يوم';
        if (n == 0) return 'بينتهي النهارده';
        return 'باقي $n يوم';
      }
      final expired = rows.where((r) => (r['daysLeft'] as num) < 0).length;
      final w7 = rows.where((r) => (r['daysLeft'] as num) >= 0 && (r['daysLeft'] as num) <= 7).length;
      final w15 = rows.where((r) => (r['daysLeft'] as num) > 7 && (r['daysLeft'] as num) <= 15).length;
      final w30 = rows.where((r) => (r['daysLeft'] as num) > 15).length;
      return ReportTable('قربت تنتهي (الصلاحية)', ['الصنف', 'الكمية', 'تاريخ الانتهاء', 'الحالة'], [
        // the server sends a Cairo-midnight instant; render it as the local calendar day, not the UTC one
        for (final r in rows) [r['name'], _q(r['unitType'] == 'WEIGHT', r['qty']), _expDay(r['expiry']), left(r['daysLeft'])],
      ], notes: ['منتهي: $expired  |  باقي 7 أيام أو أقل: $w7  |  8-15 يوم: $w15  |  16-30 يوم: $w30', 'البيع بيطلع الأقرب انتهاء الأول تلقائيًا (FEFO).']);
    case 'stock':
      return ReportTable('المخزون والنواقص', ['الصنف', 'الرصيد', 'الحد الأدنى'], [
        for (final r in ((d['low'] ?? []) as List).cast<Map<String, dynamic>>()) ['${r['name']}', _q(r['unitType'] == 'WEIGHT', r['stock']), _q(r['unitType'] == 'WEIGHT', r['minStock'])],
      ], notes: ['عدد الأصناف: ${d['itemCount']}', 'قيمة المخزن بالتكلفة: ${_m(d['stockValueAtCostPiasters'] ?? 0)}', 'الأصناف دي وصلت للحد الأدنى أو أقل:']);
  }
  return ReportTable('', [], []);
}

const _tabs = [('day', 'حسب اليوم'), ('pnl', 'الشهر'), ('item', 'حسب الصنف'), ('dead', 'الراكد'), ('cashier', 'حسب الكاشير'), ('shifts', 'الورديات'), ('close', 'إقفال الكاشير'), ('returns', 'المرتجعات'), ('balances', 'الأرصدة'), ('stock', 'المخزون والنواقص'), ('expiry', 'الصلاحية')];

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, required this.api});
  final Api api;
  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  DateTime from = DateTime.now(), to = DateTime.now();
  String tab = 'day';
  String month = dayText(DateTime.now()).substring(0, 7);
  Map<String, dynamic>? data;
  bool busy = false;
  String shopName = '';
  String? logo;

  @override
  void initState() {
    super.initState();
    _load();
    widget.api.get('/settings').then((s) { if (mounted && s is Map) setState(() => shopName = '${s['brandName'] ?? s['shopName']}'); }).catchError((_) {});
    widget.api.get('/settings/logo').then((s) { if (mounted && s is Map) logo = s['data'] as String?; }).catchError((_) {});
  }

  /// قطاعي / جملة: a filter on the per-line classification, so the wholesale business can be read on its own.
  String priceFilter = 'ALL';

  Future<void> _load() async {
    setState(() => busy = true);
    final path = tab == 'expiry' ? '/stock/expiring?days=30'
      : tab == 'close' ? '/reports/cashier-day?date=${dayText(from)}'
      : tab == 'stock' ? '/reports/stock'
      : tab == 'pnl' ? '/reports/pnl?month=$month'
      : tab == 'balances' ? '/parties/balances'
      : tab == 'dead' ? '/reports/dead-stock?from=${dayText(from)}&to=${dayText(to)}'
      : '/reports/${tab == 'day' ? 'by-day' : tab == 'item' ? 'by-item' : tab == 'cashier' ? 'by-cashier' : tab}?from=${dayText(from)}&to=${dayText(to)}'
        '${tab == 'item' && priceFilter != 'ALL' ? '&priceList=$priceFilter' : ''}';
    final r = await guard(context, () => widget.api.get(path));
    if (mounted) setState(() { data = r is List ? {'rows': r} : r as Map<String, dynamic>?; busy = false; });
  }

  void _preset(DateTime a, DateTime b) { setState(() { from = a; to = b; }); _load(); }

  void _shiftMonth(int d) {
    final y = int.parse(month.substring(0, 4)), m = int.parse(month.substring(5, 7)) + d;
    final dt = DateTime(y, m, 1);
    setState(() => month = '${dt.year}-${dt.month.toString().padLeft(2, '0')}');
    _load();
  }

  Future<void> _pick(bool isFrom) async {
    final d = await showDatePicker(context: context, initialDate: isFrom ? from : to, firstDate: DateTime(2020), lastDate: DateTime.now().add(const Duration(days: 1)));
    if (d == null) return;
    setState(() { if (isFrom) { from = d; if (to.isBefore(d)) to = d; } else { to = d; if (from.isAfter(d)) from = d; } });
    _load();
  }

  String get period => tab == 'close' ? 'يوم ${dayText(from)}' : tab == 'stock' || tab == 'expiry' ? 'الآن' : tab == 'pnl' ? 'شهر $month' : tab == 'balances' ? 'حتى النهارده' : 'من ${dayText(from)} إلى ${dayText(to)}';

  // تصدير التقرير: إكسل حقيقي (.xlsx) أو ملف PDF - الاتنين بسطر الإجمالي فوق (أحمد ٢١:٠٤)
  Future<void> _excel(ReportTable t) => saveExportFile(context, title: 'حفظ التقرير إكسل', fileName: 'تقرير-${dayText(from)}-${dayText(to)}.xlsx', bytes: buildXlsx(sheetName: t.title, headers: t.headers, rows: t.rows, totals: t.totals), ext: 'xlsx', saved: 'اتحفظ التقرير. افتحه بالإكسل.');

  Future<void> _pdf(ReportTable t) async {
    final bytes = await buildTablePdf(shop: shopName, logo: decodeLogo(logo), title: t.title, period: period, headers: t.headers, rows: t.rows, totals: t.totals);
    if (mounted) await saveExportFile(context, title: 'حفظ التقرير PDF', fileName: 'تقرير-${dayText(from)}-${dayText(to)}.pdf', bytes: bytes, ext: 'pdf', saved: 'اتحفظ التقرير PDF.');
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
        if (tab == 'pnl') ...[
          IconButton(key: const Key('monthPrev'), icon: const Icon(Icons.chevron_right), onPressed: () => _shiftMonth(-1)),
          Text(month, key: const Key('monthLabel'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          IconButton(key: const Key('monthNext'), icon: const Icon(Icons.chevron_left), onPressed: () => _shiftMonth(1)),
        ] else if (tab != 'stock' && tab != 'balances' && tab != 'expiry') ...[
          OutlinedButton.icon(key: const Key('fromBtn'), onPressed: () => _pick(true), icon: const Icon(Icons.event), label: Text('من ${dayText(from)}')),
          if (tab != 'close') OutlinedButton.icon(key: const Key('toBtn'), onPressed: () => _pick(false), icon: const Icon(Icons.event), label: Text('إلى ${dayText(to)}')),
        ],
        if (tab != 'pnl' && tab != 'stock' && tab != 'balances' && tab != 'expiry') ...[
          ActionChip(key: const Key('pToday'), label: const Text('النهارده'), onPressed: () => _preset(today, today)),
          ActionChip(label: const Text('إمبارح'), onPressed: () => _preset(today.subtract(const Duration(days: 1)), today.subtract(const Duration(days: 1)))),
          ActionChip(label: const Text('آخر 7 أيام'), onPressed: () => _preset(today.subtract(const Duration(days: 6)), today)),
          ActionChip(label: const Text('الشهر ده'), onPressed: () => _preset(DateTime(now.year, now.month, 1), today)),
          ActionChip(label: const Text('الشهر اللي فات'), onPressed: () => _preset(DateTime(now.year, now.month - 1, 1), DateTime(now.year, now.month, 0))),
        ],
        if (tab == 'item') ...[
          for (final f in [('ALL', 'الكل'), ('RETAIL', 'قطاعي'), ('WHOLESALE', 'جملة')])
            ChoiceChip(key: Key('price-${f.$1}'), label: Text(f.$2), selected: priceFilter == f.$1,
              onSelected: (_) { setState(() { priceFilter = f.$1; data = null; }); _load(); }),
        ],
        if (t != null) ...[
          OutlinedButton.icon(key: const Key('exportExcel'), onPressed: () => _excel(t), icon: const Icon(Icons.table_view), label: const Text('إكسل')),
          OutlinedButton.icon(key: const Key('exportPdf'), onPressed: () => _pdf(t), icon: const Icon(Icons.picture_as_pdf_outlined), label: const Text('PDF')),
          OutlinedButton.icon(key: const Key('printReport'), onPressed: () => _print(t), icon: const Icon(Icons.print), label: const Text('طباعة')),
        ],
      ]),
      const SizedBox(height: 8),
      Padding(padding: const EdgeInsets.only(top: 8), child: Align(alignment: AlignmentDirectional.centerStart, child: ShopBrand(api: widget.api, logoHeight: 36))),
      // On a wide screen the tabs wrap and all of them stay visible (they used to scroll off
      // the edge). On a phone there is no room to wrap nine tabs into rows, so they stay on one
      // line and scroll sideways, which is what the phone had before.
      LayoutBuilder(builder: (ctx, cons) {
        final chips = [
          for (final x in _tabs) ChoiceChip(
            key: Key('tab-${x.$1}'),
            label: Text(x.$2),
            selected: tab == x.$1,
            onSelected: (_) { setState(() { tab = x.$1; data = null; }); _load(); },
          ),
        ];
        if (cons.maxWidth < 600) {
          return SingleChildScrollView(scrollDirection: Axis.horizontal,
            child: Row(children: [for (final c in chips) Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: c)]));
        }
        return Wrap(spacing: 6, runSpacing: 6, children: chips);
      }),
      const SizedBox(height: 8),
      Expanded(child: busy ? const Center(child: CircularProgressIndicator()) : tab == 'balances' ? _balancesView() : (t == null ? const Center(child: CircularProgressIndicator()) : _view(t))),
    ]));
  }

  Widget _balancesView() {
    final rows = ((data?['rows'] ?? []) as List).cast<Map<String, dynamic>>();
    final rec = (data?['receivablesPiasters'] as num?)?.toInt() ?? 0, pay = (data?['payablesPiasters'] as num?)?.toInt() ?? 0,
        custCredit = (data?['customerCreditsPiasters'] as num?)?.toInt() ?? 0;
    if (rows.isEmpty) return const Center(child: Text('مفيش أرصدة مفتوحة. كل الحسابات صفر.', key: Key('emptyBalances')));
    return ListView(children: [
      Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('ليّنا على العملاء: ${fmtMoney(rec)}   |   علينا للموردين: ${fmtMoney(pay)}',
        key: const Key('balancesTotals'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
      // a customer in credit is money we owe him: its own line, never netted off what the others owe
      if (custCredit > 0) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('علينا للعملاء (أرصدة سالبة): ${fmtMoney(custCredit)}',
        key: const Key('customerCredits'), style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF1B7F3B)))),
      for (final r in rows) ListTile(
        key: Key('balance-${r['id']}'),
        title: Text(r['name']),
        subtitle: Text('${r['kind']}' == 'SUPPLIER' ? 'مورد' : 'عميل'),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(fmtMoney(r['remainingPiasters']), style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.red)),
          if ((r['phone'] as String?)?.isNotEmpty == true)
            IconButton(key: Key('wa-${r['id']}'), tooltip: 'تذكير واتساب', icon: const Icon(Icons.chat, color: Colors.green), onPressed: () => _whatsapp(r)),
        ]),
      ),
    ]);
  }

  Future<void> _whatsapp(Map<String, dynamic> r) async {
    final supplier = '${r['kind']}' == 'SUPPLIER';
    final phone = '${r['phone']}'.replaceAll(RegExp(r'[^0-9]'), '');
    final intl = phone.startsWith('0') ? '2${phone}' : phone;
    final msg = supplier
        ? 'أهلاً ${r['name']}، ده تذكير من $shopName: علينا لحضرتك ${fmtMoney(r['remainingPiasters'])} جنيه. هنسوّيها قريب إن شاء الله.'
        : 'أهلاً ${r['name']}، ده تذكير من $shopName: عليك ${fmtMoney(r['remainingPiasters'])} جنيه. نتمنى السداد في أقرب وقت. شكراً.';
    final uri = Uri.parse('https://wa.me/$intl?text=${Uri.encodeComponent(msg)}');
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) toast(context, 'تعذر فتح واتساب. تأكد إن التليفون عليه واتساب والرقم صحيح.', error: true);
    }
  }

  Widget _view(ReportTable t) {
    if (t.rows.isEmpty && t.totals == null && t.notes.isEmpty) return const Center(child: Text('مفيش بيانات في الفترة دي. غيّر التاريخ.', key: Key('emptyReport')));
    // السحب الأفقي بره والسحب الرأسي جوه: كده شريط السحب الأفقي بيقعد تحت الشاشة على طول
    // (مش تحت آخر صف). وعجلة الماوس مع شيفت بتحرّكه أفقي، عشان العمود الأخير على الشمال يوصل له.
    return HScroll.builder(builder: (ctx, hc) => SingleChildScrollView(child: ShiftWheelHorizontal(controller: hc, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final n in t.notes) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text(n)),
      DataTable(
        key: const Key('reportTable'),
        columns: [for (final h in t.headers) DataColumn(label: Text(h, style: const TextStyle(fontWeight: FontWeight.bold)))],
        rows: [
          // الإجمالي أول صف: بلون مختلف وخط أكبر شوية، قبل أي سكرول
          if (t.totals != null) DataRow(color: WidgetStatePropertyAll(Theme.of(context).colorScheme.primaryContainer), cells: [for (final c in t.totals!) DataCell(Text(c, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)))]),
          for (final r in t.rows) DataRow(cells: [for (final c in r) DataCell(Text(c))]),
          if (t.totals != null) DataRow(color: WidgetStatePropertyAll(Theme.of(context).colorScheme.primaryContainer), cells: [for (final c in t.totals!) DataCell(Text(c, style: const TextStyle(fontWeight: FontWeight.bold)))]),
        ],
      ),
    ]))));
  }
}
