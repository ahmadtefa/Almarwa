import 'dart:convert';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import '../api.dart';
import '../theme.dart';
import 'table.dart';
import '../customer_statements.dart';
import '../exporter.dart';
import '../money.dart';
import '../due_now.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';
import 'ui.dart';

String _paperDate(dynamic at) {
  final d = DateTime.tryParse('${at ?? ''}');
  if (d == null) return '';
  final l = d.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(l.day)}/${two(l.month)}/${l.year}';
}

/// صفوف كشف الحساب على الورق: نفس سطور الشاشة ونفس ترتيبها، من غير أي حساب جديد.
List<List<String>> statementPdfRows(List ledger) => [
      for (final m in ledger) [
        // التاريخ بس على الورق: الوقت مش محتاج، والوقت مع التاريخ بيلف ترتيبه في العربي.
        // وبيتقري بساعة المحل زي الشاشة بالظبط، مش بساعة السيرفر.
        _paperDate(m['at']),
        '${m['label']}${(m['note'] ?? '') == '' ? '' : ' - ${m['note']}'}${m['reversed'] == true ? '  (معكوسة)' : ''}',
        ((m['debitPiasters'] as num?) ?? 0) == 0 ? '' : fmtMoney((m['debitPiasters'] as num).toInt()),
        ((m['creditPiasters'] as num?) ?? 0) == 0 ? '' : fmtMoney((m['creditPiasters'] as num).toInt()),
        fmtMoney(((m['balancePiasters'] as num?) ?? 0).toInt()),
      ],
    ];

/// Optional customer / supplier accounts: statement (bought, paid, remaining) and one small payment form. Owner and manager.
/// One party record, two doors: [kind] decides which list this screen is - customers or suppliers.
class PartiesScreen extends StatefulWidget {
  const PartiesScreen({super.key, required this.api, this.kind = 'CUSTOMER', this.openPartyId});
  final Api api;
  final String kind;
  /// كشف حساب يفتح على عميل بعينه: من الفاتورة «كشف حساب العميل» بينده الشاشة دي على صاحبها.
  final int? openPartyId;
  /// The page lays itself out for the window it is given, so it asks for little: the
  /// statement's own numbers sit at the left edge, and a page wider than the window
  /// pushes them off the screen.
  static const double minPageWidth = 760;
  @override
  State<PartiesScreen> createState() => _PartiesScreenState();
}

class _PartiesScreenState extends State<PartiesScreen> {
  List<dynamic> parties = [];
  List<dynamic> purchases = [];
  /// خطة تقسيط العميل المفتوح بسطورها (بترجع من /installments?partyId=)، عشان الكشف يوضّح كل قسط.
  List<dynamic> stPlans = [];
  /// التاب المختار في قسم التقسيط (خطة التقسيط اللي بتتعرض)
  int? stPlanTab;
  /// فاتورة كل خطة كاملة (سطورها وخصم فاتورتها)، بمفتاح رقم الفاتورة — بتتجاب من نفس مسار الفاتورة
  final Map<int, Map> stPlanSales = {};
  Map<String, dynamic>? st;
  final search = TextEditingController();
  Map<int, int> balances = {}; // id -> remaining, from the balances screen's own numbers
  /// «الأعلى شراءً» is the default order: the biggest buyer first. The debt view is the same accounts with
  /// what is still owed in front. Both numbers come from the server, so the order matches what is written.
  String sort = 'value';
  String view = 'buy'; // buy | debt
  bool canSeeDebt = false; // the balances need the reports permission
  /// تاب العملاء: الكل / عليهم باقي / مسددين / عملاء تقسيط
  String tab = 'all';
  /// عملاء عندهم جدول أقساط: id -> {nextDueAt, nextPiasters, lateCount, remainingPiasters}
  Map<int, dynamic> plans = {};
  List<dynamic> loyaltyPhones = []; // numbers that accumulate without a customer record
  Map<String, dynamic>? loyalty; // the opened customer's loyalty summary
  bool get isSupplier => widget.kind == 'SUPPLIER';
  String get kindWord => isSupplier ? 'مورد' : 'عميل';
  String shopName = '';
  String? logo;
  /// مقبض قسم التقسيط: الدوس على فاتورة في جدول الفواتير بينزل على أقساطها
  final GlobalKey _instKey = GlobalKey();
  /// المدة اللي الكشف بيتقرا فيها: من غير تاريخ = من أول حركة، ومن غير «إلى» = لحد النهارده.
  DateTime? from, to;

  @override
  void initState() {
    super.initState();
    _load();
    // جاي من فاتورة: الكشف بيفتح على العميل ده على طول، مش على القايمة
    if (widget.openPartyId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _open(widget.openPartyId!); });
    }
    widget.api.get('/settings').then((s) { if (mounted && s is Map) setState(() => shopName = '${s['brandName'] ?? s['shopName']}'); }).catchError((_) {});
    widget.api.get('/settings/logo').then((s) { if (mounted && s is Map) logo = s['data'] as String?; }).catchError((_) {});
  }

  /// نسخة احتياطية من العملاء/الموردين زي الأصناف بالظبط: CSV أو إكسل أو PDF (أحمد ٢١:٠٥)
  List<String> get _exportHeaders => isSupplier
      ? ['الاسم', 'التليفون', 'المتبقي علينا (جنيه)']
      : ['الاسم', 'التليفون', 'إجمالي المشتريات (جنيه)', 'الخصم %', 'المتبقي عليه (جنيه)'];

  List<List<String>> _exportRows() => [
        for (final p in shown)
          isSupplier
              ? ['${p['name']}', '${p['phone'] ?? ''}', ((balances[p['id']] ?? 0) / 100).toStringAsFixed(2)]
              : ['${p['name']}', '${p['phone'] ?? ''}', (((p['purchasesPiasters'] as num?) ?? 0) / 100).toStringAsFixed(2), '${p['discountPct'] ?? 0}', ((balances[p['id']] ?? 0) / 100).toStringAsFixed(2)],
      ];

  Future<void> _export(String kind) async {
    final title = isSupplier ? 'الموردون' : 'العملاء';
    if (kind == 'csv') {
      await saveExportFile(context, title: 'حفظ $title', fileName: '$title.csv', bytes: utf8.encode(csvOfRows(_exportHeaders, _exportRows())), ext: 'csv', saved: 'اتحفظت نسخة $title. افتحها بالإكسل.');
    } else if (kind == 'xlsx') {
      await saveExportFile(context, title: 'حفظ $title إكسل', fileName: '$title.xlsx', bytes: buildXlsx(sheetName: title, headers: _exportHeaders, rows: _exportRows()), ext: 'xlsx', saved: 'اتحفظت نسخة $title. افتحها بالإكسل.');
    } else if (!isSupplier) {
      // كشف حساب كامل، مش قايمة أسماء: كل عميل على الشاشة له صفحته، فيها فواتيره ودفعاته وأقساطه.
      final ids = [for (final p in shown) (p['id'] as num).toInt()];
      try {
        final bytes = await guard(context, () => customersStatementPdf(api: widget.api, ids: ids, shop: shopName, logo: decodeLogo(logo)));
        if (bytes != null && mounted) {
          await saveExportFile(context, title: 'حفظ كشف حساب العملاء', fileName: 'كشف حساب العملاء.pdf', bytes: bytes, ext: 'pdf',
            saved: 'اتحفظ كشف حساب العملاء (${ids.length} عميل).');
        }
      } catch (_) {
        // الملف بيتبني من كذا جدول: أي حاجة تفشل تقول للمستخدم وتجرّب تاني، ومفيش شاشة حمرا
        if (mounted) toast(context, 'تعذر تجهيز كشف الحساب. جرّب تاني.', error: true);
      }
    } else {
      final bytes = await buildTablePdf(shop: shopName, logo: decodeLogo(logo), title: title, period: 'الآن', headers: _exportHeaders, rows: _exportRows());
      if (mounted) await saveExportFile(context, title: 'حفظ $title PDF', fileName: '$title.pdf', bytes: bytes, ext: 'pdf', saved: 'اتحفظت نسخة $title.');
    }
  }

  Future<void> _load() async {
    final r = await guard(context, () => widget.api.get('/parties?kind=${widget.kind}${sort == 'value' ? '&sort=value' : ''}'));
    if (mounted && r != null) setState(() => parties = r as List);
    try {
      final b = await widget.api.get('/parties/balances');
      if (b is Map && b['rows'] is List) {
        final real = <int, int>{ for (final x in (b['rows'] as List)) (x['id'] as int): (x['remainingPiasters'] as int) };
        if (mounted) setState(() { balances = real; canSeeDebt = true; });
      }
    } on ApiError { /* no reports permission: no balances column */ }
    if (!isSupplier) {
      try {
        final p = await widget.api.get('/installments/customers');
        final rows = p is Map ? ((p['rows'] as List?) ?? const []) : const [];
        if (mounted) setState(() => plans = { for (final x in rows) (x['partyId'] as int): x });
      } on ApiError { if (mounted) setState(() => plans = {}); }
    }
    if (!isSupplier) {
      try {
        final l = await widget.api.get('/loyalty/phones');
        if (mounted && l is List) setState(() => loyaltyPhones = l.where((x) => x['partyId'] == null).toList());
      } on ApiError { /* no loyalty permission: the list still works */ }
    }
    if (st != null) _open(st!['party']['id']);
  }

  /// The loyalty line for one customer: total, tier, and the reset that never touches a sale.
  Future<void> _loadLoyalty(int partyId) async {
    final p = parties.firstWhere((x) => x['id'] == partyId, orElse: () => null);
    final phone = '${p?['phone'] ?? ''}'.trim();
    if (phone.isEmpty) { if (mounted) setState(() => loyalty = {'missingPhone': true}); return; }
    try {
      final r = await widget.api.get('/loyalty/phone/$phone');
      if (mounted) setState(() => loyalty = r as Map<String, dynamic>);
    } on ApiError { if (mounted) setState(() => loyalty = null); }
  }

  Future<void> _resetLoyalty(int partyId, String name, int totalPiasters) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: Text('تصفير مشتريات $name؟'),
      content: const Text('التصفير بيبدأ العد من أول وجديد للعميل ده، وبيتسجل بتاريخه. '
          'كل الفواتير والأرصدة والمبيعات بتفضل زي ما هي - مفيش فاتورة بتتحذف ولا رقم بيتغير.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('confirmResetLoyalty'), onPressed: () => Navigator.pop(ctx, true), child: const Text('صفّر المشتريات'))],
    ));
    if (ok != true) return;
    final r = await guard(context, () => widget.api.post('/parties/$partyId/reset-loyalty', {}));
    if (r != null) { toast(context, 'اتصفّرت مشتريات العميل من تاريخ النهارده، والفواتير زي ما هي.'); await _loadLoyalty(partyId); await _load(); }
  }

  List<dynamic> get shown {
    final q = search.text.trim();
    var list = q.isEmpty ? [...parties]
        : parties.where((p) => '${p['name']}'.contains(q) || '${p['phone'] ?? ''}'.contains(q)).toList();
    if (!isSupplier) {
      list = list.where((p) {
        final debt = balances[p['id']] ?? 0;
        if (tab == 'due') return debt > 0;
        if (tab == 'paid') return debt <= 0;
        if (tab == 'installment') return plans.containsKey(p['id']);
        return true;
      }).toList();
    }
    int cmp(dynamic a, dynamic b) {
      if (sort == 'name') return '${a['name']}'.compareTo('${b['name']}');
      if (sort == 'debt') {
        final c = (balances[b['id']] ?? 0).compareTo(balances[a['id']] ?? 0);
        if (c != 0) return c;
      } else {
        final c = (((b['purchasesPiasters'] as num?) ?? 0).compareTo(((a['purchasesPiasters'] as num?) ?? 0)));
        if (c != 0) return c;
      }
      return '${a['name']}'.compareTo('${b['name']}');
    }
    list.sort(cmp);
    return list;
  }

  /// خطة التقسيط الكاملة للعميل: بتيجي من نفس مسار شاشة التقسيط، فمفيش حساب جديد ولا مصدر تاني للأرقام.
  Future<void> _loadPlan(int id) async {
    try {
      final r = await widget.api.get('/installments?partyId=$id');
      if (!mounted) return;
      final list = r is List ? r : const [];
      final mine = list.where((p) => p is Map && (p['partyId'] == id || p['party']?['id'] == id)).toList();
      setState(() => stPlans = mine.isEmpty && list.isNotEmpty ? list : mine);
      for (final p in stPlans.whereType<Map>()) {
        final n = (p['saleNumber'] as num?)?.toInt();
        if (n != null) _loadPlanLines(n);
      }
    } on ApiError {
      if (mounted) setState(() => stPlans = []);
    }
  }

  /// فاتورة الخطة كاملة (سطورها وخصم فاتورتها) — من نفس مسار الفاتورة برقمها، مفيش حساب جديد.
  Future<void> _loadPlanLines(int saleNumber) async {
    if (stPlanSales.containsKey(saleNumber)) return;
    try {
      final r = await widget.api.get('/sales/$saleNumber');
      if (!mounted) return;
      setState(() => stPlanSales[saleNumber] = r is Map ? Map<String, dynamic>.from(r) : const <String, dynamic>{});
    } on ApiError {
      // صلاحية الأصناف مش متاحة (كاشير) — بنكمل بالخطط بس من غير ما نوقف الكشف
      if (mounted) setState(() => stPlanSales[saleNumber] = const <String, dynamic>{});
    }
  }

  Future<void> _open(int id) async {
    final r = await guard(context, () => widget.api.get('/parties/$id$_periodQuery'));
    if (mounted && r != null) setState(() => st = r as Map<String, dynamic>);
    loyalty = null;
    stPlans = [];
    stPlanTab = null;
    stPlanSales.clear();
    if (!isSupplier) { _loadLoyalty(id); _loadPlan(id); }

    purchases = [];
    if (isSupplier) {
      // the supplier's own purchase invoices, so the list opens what he bought
      try {
        final p = await widget.api.get('/purchases?supplierId=$id');
        if (mounted && p is List) setState(() => purchases = p);
      } on ApiError { /* no purchase permission: the statement still shows the balance */ }
    }
  }

  Future<void> _add() async {
    final name = TextEditingController(), phone = TextEditingController(), disc = TextEditingController(),
        code = TextEditingController(), addr = TextEditingController(), limit = TextEditingController();
    var supplier = isSupplier;
    final ok = await showDialog<bool>(context: context, builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(scrollable: true, 
      title: Text(isSupplier ? 'مورد جديد' : 'عميل جديد'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('partyName'), controller: name, decoration: const InputDecoration(labelText: 'الاسم')),
        TextField(key: const Key('partyPhone'), controller: phone, decoration: const InputDecoration(labelText: 'التليفون (اختياري)')),
        if (!supplier) TextField(key: const Key('partyCode'), controller: code, decoration: const InputDecoration(labelText: 'الكود (اختياري)', helperText: 'اللي على ورق العميل القديم. بيطبع على كشف حسابه.')),
        if (!supplier) TextField(key: const Key('partyAddress'), controller: addr, decoration: const InputDecoration(labelText: 'العنوان (اختياري)', helperText: 'بيطبع على كشف حسابه.')),
        if (!supplier) TextField(key: const Key('partyDiscount'), controller: disc, keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'خصم ثابت % (اختياري)', helperText: 'بيتحسب لوحده في شاشة البيع لما رقمه يتكتب.')),
        if (!supplier) TextField(key: const Key('partyCreditLimit'), controller: limit, keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'حد الائتمان بالجنيه (اختياري)', helperText: 'فاضي = من غير حد. لو الآجل عدّاه، الفاتورة محتاجة موافقة مدير.')),
        if (!isSupplier) CheckboxListTile(key: const Key('partySupplier'), contentPadding: EdgeInsets.zero, value: supplier, onChanged: (v) => setD(() => supplier = v ?? false), title: const Text('ده مورّد (بنشتري منه)')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(key: const Key('partySave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ'))],
    )));
    if (ok != true || !mounted) return;
    final r = await guard(context, () => widget.api.post('/parties', {'name': name.text, 'phone': phone.text, 'kind': supplier ? 'SUPPLIER' : 'CUSTOMER',
      if (disc.text.trim().isNotEmpty) 'discountPct': int.tryParse(disc.text.trim()) ?? -1,
      if (!supplier) 'code': code.text, if (!supplier) 'address': addr.text,
      if (!supplier) 'creditLimitPiasters': limit.text.trim().isEmpty ? null : parseMoney(limit.text)}));
    if (r != null) { await _load(); _open(r['id'] as int); }
  }

  /// Edit a customer's name, phone or standing discount (suppliers: name and phone).
  Future<void> _edit() async {
    final p = st!['party'];
    final supplier = p['kind'] == 'SUPPLIER';
    final name = TextEditingController(text: '${p['name']}'), phone = TextEditingController(text: '${p['phone'] ?? ''}'),
        disc = TextEditingController(text: (p['discountPct'] as int? ?? 0) > 0 ? '${p['discountPct']}' : ''),
        code = TextEditingController(text: '${p['code'] ?? ''}'), addr = TextEditingController(text: '${p['address'] ?? ''}'),
        limit = TextEditingController(text: (p['creditLimitPiasters'] as int?) != null ? '${((p['creditLimitPiasters'] as int) / 100).toStringAsFixed(2)}' : '');
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(scrollable: true,
      title: Text('تعديل ${p['name']}'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('editPartyName'), controller: name, decoration: const InputDecoration(labelText: 'الاسم')),
        TextField(key: const Key('editPartyPhone'), controller: phone, decoration: InputDecoration(labelText: supplier ? 'التليفون (اختياري)' : 'التليفون (اختياري) - بيتحسب عليه الولاء والخصم')),
        if (!supplier) TextField(key: const Key('editPartyCode'), controller: code, decoration: const InputDecoration(labelText: 'الكود (اختياري)', helperText: 'اللي على ورق العميل القديم. بيطبع على كشف حسابه.')),
        if (!supplier) TextField(key: const Key('editPartyAddress'), controller: addr, decoration: const InputDecoration(labelText: 'العنوان (اختياري)', helperText: 'بيطبع على كشف حسابه.')),
        if (!supplier) TextField(key: const Key('editPartyDiscount'), controller: disc, keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'خصم ثابت % (اختياري)', helperText: 'صفر أو فاضي = مفيش خصم. بيتحسب لوحده في شاشة البيع لما رقمه يتكتب.')),
        if (!supplier) TextField(key: const Key('editPartyCreditLimit'), controller: limit, keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'حد الائتمان بالجنيه (اختياري)', helperText: 'فاضي = من غير حد. لو الآجل عدّاه، الفاتورة محتاجة موافقة مدير.')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')), FilledButton(key: const Key('editPartySave'), onPressed: () => Navigator.pop(context, true), child: const Text('حفظ'))],
    ));
    if (ok != true || !mounted) return;
    final r = await guard(context, () => widget.api.patch('/parties/${p['id']}', {
      'name': name.text, 'phone': phone.text,
      if (!supplier) 'discountPct': disc.text.trim().isEmpty ? 0 : int.tryParse(disc.text.trim()) ?? -1,
      if (!supplier) 'code': code.text, if (!supplier) 'address': addr.text,
      if (!supplier) 'creditLimitPiasters': limit.text.trim().isEmpty ? null : parseMoney(limit.text),
    }));
    if (r != null) { toast(context, 'اتحفظ التعديل.'); await _load(); _open(p['id'] as int); }
  }

  /// A wrong payment, or goods typed on the account by mistake, is cancelled, not deleted: the statement keeps
  /// both lines, with the reason.
  Future<void> _reverse(int partyId, Map e) async {
    final pay = e['kind'] == 'PAYMENT', label = pay ? 'عكس دفعة' : 'عكس بضاعة';
    final reason = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(scrollable: true,
      title: Text(label),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('${pay ? 'الدفعة' : 'البضاعة'} ${fmtMoney(e['amountPiasters'])} هتفضل ظاهرة في الكشف ومعاها سطر يلغيها. الحساب بيرجع زي ما كان قبلها.'),
        if ((e['drawerPiasters'] ?? 0) != 0) const Padding(padding: EdgeInsets.only(top: 6), child: Text('الدفعة دي كانت على الدرج: الفلوس هترجع في درج الوردية المفتوحة دلوقتي.')),
        TextField(key: const Key('reverseReason'), controller: reason, maxLength: 100, decoration: const InputDecoration(labelText: 'السبب (مطلوب)')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('reverseSave'), onPressed: () => Navigator.pop(context, true), child: Text(pay ? 'اعكس الدفعة' : 'اعكس البضاعة'))],
    ));
    if (ok != true || !mounted) return;
    final r = await guard(context, () => widget.api.post('/parties/$partyId/entry/${e['id']}/reverse', {'reason': reason.text}));
    if (r != null) { toast(context, pay ? 'الدفعة اتعكست.' : 'البضاعة اتعكست.'); _open(partyId); }
  }

  Future<void> _entry(String kind) async {
    final supplier = st!['party']['kind'] == 'SUPPLIER';
    // a purchase, an opening balance from the shop's old books, or money a supplier handed back: the last two are
    // typed once by the owner and carry a reason, so they are never a guess
    final needsReason = kind == 'OPENING' || kind == 'SUPPLIER_REFUND';
    final amount = TextEditingController(), note = TextEditingController();
    var drawer = false;
    // طريقة الدفع: كاش هي الافتراضي، والكارت البنكي ما بيلمسش الدرج
    var method = 'CASH';
    final moneyMoves = kind == 'PAYMENT' || kind == 'SUPPLIER_REFUND';
    final title = switch (kind) {
      'PURCHASE' => 'بضاعة اتسلمت (آجل)',
      'OPENING' => 'رصيد افتتاحي من البرنامج القديم',
      'SUPPLIER_REFUND' => 'مبلغ مسترد من المورّد',
      _ => supplier ? 'دفعنا للمورّد' : 'العميل دفع',
    };
    final ok = await showDialog<bool>(context: context, builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(scrollable: true, 
      title: Text(title),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('entryAmount'), controller: amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'المبلغ')),
        TextField(key: const Key('entryNote'), controller: note, decoration: InputDecoration(labelText: needsReason ? 'السبب (مطلوب)' : 'ملاحظة (اختياري)')),
        if (moneyMoves) ...[
          const SizedBox(height: 6),
          SegmentedButton<String>(key: const Key('entryMethod'), segments: const [ButtonSegment(value: 'CASH', label: Text('كاش')), ButtonSegment(value: 'CARD', label: Text('كارت'))],
            selected: {method}, onSelectionChanged: (v) => setD(() { method = v.first; if (method != 'CASH') drawer = false; })),
        ],
        if (moneyMoves && method == 'CASH') CheckboxListTile(key: const Key('entryDrawer'), contentPadding: EdgeInsets.zero, value: drawer, onChanged: (v) => setD(() => drawer = v ?? false),
          title: Text(kind == 'SUPPLIER_REFUND' ? 'الفلوس دخلت درج الكاش' : supplier ? 'اتدفع من درج الكاش' : 'اتحط في درج الكاش')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(key: const Key('entrySave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ'))],
    )));
    if (ok != true || !mounted) return;
    final p = parseMoney(amount.text);
    if (p == null || p <= 0) { toast(context, 'المبلغ غير صحيح. اكتب أرقام فقط مثل 250 أو 250.50.', error: true); return; }
    if (needsReason && note.text.trim().length < 2) { toast(context, 'السبب مطلوب. اكتب سبب الحركة.', error: true); return; }
    final r = await guard(context, () => widget.api.post('/parties/${st!['party']['id']}/entry', {'kind': kind, 'amountPiasters': p, 'note': note.text, 'fromDrawer': drawer, 'method': method}));
    if (r != null) {
      // the balance changed side: say so instead of leaving the owner to notice it later
      final left = (r['remainingPiasters'] as num?)?.toInt() ?? 0;
      toast(context, r['flipped'] == true
        ? 'اتسجل. خد بالك: الرصيد اتقلب — بقى ${left < 0 ? 'لينا عنده' : 'علينا'} ${fmtMoney(left.abs())}.'
        : 'اتسجل.');
      _open(st!['party']['id']);
    }
  }

  /// Loyalty line: what the number has accumulated, its tier, and the reset. Nothing here changes a sale.
  Widget _loyaltyBlock(Map<String, dynamic> s) {
    final l = loyalty;
    if (l == null) return const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('المشتريات المتراكمة: بتتحسب...', style: TextStyle(fontSize: 13)));
    if (l['missingPhone'] == true) {
      return const Padding(padding: EdgeInsets.symmetric(vertical: 6),
        child: Text('المشتريات المتراكمة: مفيش رقم تليفون للعميل ده. اكتب رقمه من التعديل عشان التجميع يتحسب.', style: TextStyle(fontSize: 13)));
    }
    final tier = l['tier'] as Map<String, dynamic>?;
    final next = l['nextTier'] as Map<String, dynamic>?;
    return Container(
      key: const Key('loyaltyBlock'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('المشتريات المتراكمة: ${fmtMoney(l['totalPiasters'] ?? 0)}', style: const TextStyle(fontWeight: FontWeight.bold)),
        const Text('محسوبة بالرقم ده من آخر تصفير', key: Key('loyaltyMeaning'), style: TextStyle(fontSize: 12)),
        Text(tier == null ? 'لسه ما وصلش لأي شريحة.' : 'الشريحة: ${tier['name']}', style: const TextStyle(fontSize: 13)),
        if (next != null) Text('فاضل ${fmtMoney(l['toNextPiasters'] ?? 0)} للشريحة «${next['name']}»', style: const TextStyle(fontSize: 13)),
        if (l['hasReset'] == true) Text('آخر تصفير: ${fmtWhen(l['sinceAt'])}', style: const TextStyle(fontSize: 12)),
        const SizedBox(height: 6),
        OutlinedButton.icon(key: const Key('resetLoyalty'), onPressed: () => _resetLoyalty(s['party']['id'] as int, '${s['party']['name']}', (l['totalPiasters'] as num?)?.toInt() ?? 0),
          icon: const Icon(Icons.restart_alt, size: 18), label: const Text('تصفير المشتريات')),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      // القايمة أولوية: كشف الحساب يفتح صفحة لوحده لحد ما الشاشة تبقى عريضة أوي (١٥٠٠ بكسل)
      final narrow = box.maxWidth < 760;
      final single = box.maxWidth < 1500;
      if (single) {
        return Padding(padding: EdgeInsets.all(narrow ? 8 : 12),
          child: st == null ? _list(narrow: narrow) : Card(child: Padding(padding: const EdgeInsets.all(10), child: _statement(narrow: true))));
      }
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _list(narrow: false)),
          const VerticalDivider(width: 1),
          SizedBox(width: 420, child: _statement(narrow: false)),
        ]),
      );
    });
  }

  /// The accounts as a real table: a header row, a number for every row, the money in its own column.
  /// «المشتريات» leads with what he bought, «المديونية» leads with what is still owed; the other number stays
  /// beside it so nobody has to open the account to compare.
  Widget _list({required bool narrow}) {
    final rows = shown;
    final debtFirst = view == 'debt';
    final nameCol = AlCol(isSupplier ? 'المورّد' : 'العميل', flex: 6);
    final boughtCol = AlCol(isSupplier ? 'المشتريات من المورّد' : 'المشتريات', flex: 3, align: TextAlign.center);
    final debtCol = AlCol(isSupplier ? 'اللي علينا له' : 'المتبقي عليه', flex: 3, align: TextAlign.center);
    const statusCol = AlCol('الحالة', width: 88, align: TextAlign.center);
    // تاب التقسيط بيبدّل عمود المشتريات بعمود القسط الجاي: التاريخ والمبلغ اللي جاي
    const nextCol = AlCol('القسط الجاي', flex: 3, align: TextAlign.center);
    final cols = narrow
        ? [nameCol, debtFirst ? debtCol : boughtCol]
        : (tab == 'installment'
            ? [nameCol, nextCol, debtCol, statusCol]
            : [nameCol, if (debtFirst) debtCol else boughtCol, if (debtFirst) boughtCol else debtCol, statusCol]);
    final totalBought = rows.fold<int>(0, (a, p) => a + (((p['purchasesPiasters'] as num?) ?? 0).toInt()));
    final totalDebt = rows.fold<int>(0, (a, p) => a + ((balances[p['id']] ?? 0) > 0 ? (balances[p['id']] ?? 0) : 0));
    // الأرقام اللي فوق الجدول بتحسب على كل الحسابات، مش على نتيجة البحث: دي صورة المحل مش صورة البحث
    final allBought = parties.fold<int>(0, (a, p) => a + (((p['purchasesPiasters'] as num?) ?? 0).toInt()));
    final allDebt = parties.fold<int>(0, (a, p) => a + ((balances[p['id']] ?? 0) > 0 ? (balances[p['id']] ?? 0) : 0));
    final debtCount = parties.where((p) => (balances[p['id']] ?? 0) > 0).length;
    Widget total(String text) => Text(text, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: headFg(context), fontFeatures: const [FontFeature.tabularFigures()]));
    final footer = narrow
        ? <Widget>[Text('الإجمالي (${rows.length})', style: _totalStyle), total(fmtMoney(debtFirst ? totalDebt : totalBought))]
        : (tab == 'installment'
            ? <Widget>[Text('الإجمالي (${rows.length})', style: _totalStyle), total(fmtMoney(rows.fold<int>(0, (a, p) => a + ((((plans[p['id']]?['nextPiasters'] as num?) ?? 0)).toInt())))), total(fmtMoney(totalDebt)), const SizedBox()]
            : <Widget>[Text('الإجمالي (${rows.length})', style: _totalStyle),
                total(fmtMoney(debtFirst ? totalDebt : totalBought)),
                total(fmtMoney(debtFirst ? totalBought : totalDebt)),
                const SizedBox()]);
    return Column(children: [
      // سطر واحد: العنوان والعدد والبحث وزرار الإضافة
      Row(children: [
        Flexible(child: Text(isSupplier ? 'الموردون' : 'العملاء', maxLines: 1, overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleMedium)),
        const SizedBox(width: 6),
        Text('${rows.length}', style: TextStyle(fontSize: 12, color: mutedText(context))),
        const SizedBox(width: 10),
        Expanded(child: TextField(key: const Key('partySearch'), controller: search, textAlignVertical: TextAlignVertical.center,
          style: const TextStyle(fontSize: 13),
          decoration: InputDecoration(isDense: true, hintText: 'دوّر بالاسم أو التليفون', hintStyle: const TextStyle(fontSize: 13),
            prefixIcon: const Icon(Icons.search, size: 17), prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
          onChanged: (_) => setState(() {}))),
        const SizedBox(width: 8),
        FilledButton.icon(key: const Key('addParty'), onPressed: _add, icon: const Icon(Icons.add, size: 18),
          style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 12)),
          label: Text(isSupplier ? 'مورد جديد' : 'عميل جديد')),
      ]),
      const SizedBox(height: 6),
      // شريط التابات والفلاتر: كل حاجة في سطر واحد مضغوط، وبيتزحلق أفقيًا لو الشاشة ضيقة
      Row(children: [
        Expanded(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
        if (!isSupplier) ...[
          _chip('tabAll', 'الكل', tab == 'all', () => setState(() => tab = 'all')),
          _chip('tabDue', 'عليهم باقي', tab == 'due', () => setState(() => tab = 'due')),
          _chip('tabPaid', 'مسددين', tab == 'paid', () => setState(() => tab = 'paid')),
          _chip('tabInstallment', 'تقسيط', tab == 'installment', () => setState(() => tab = 'installment')),
          const SizedBox(width: 6),
        ],
        _chip('viewBuy', isSupplier ? 'المشتريات' : 'المشتريات', view == 'buy', () => setState(() => view = 'buy')),
        if (canSeeDebt) _chip('viewDebt', 'المديونية', view == 'debt', () => setState(() => view = 'debt')),
        const SizedBox(width: 6),
        _chip('sortValue', 'الأعلى شراءً', sort == 'value', () => setState(() => sort = 'value')),
        if (canSeeDebt) _chip('sortDebt', 'الأعلى مديونية', sort == 'debt', () => setState(() => sort = 'debt')),
        _chip('sortName', 'بالاسم', sort == 'name', () => setState(() => sort = 'name')),
        ]))),
        const SizedBox(width: 4),
        _exportBtn('exportPartiesCsv', Icons.download, 'CSV', rows.isEmpty ? null : () => _export('csv')),
        _exportBtn('exportPartiesExcel', Icons.table_view, 'إكسل', rows.isEmpty ? null : () => _export('xlsx')),
        _exportBtn('exportPartiesPdf', Icons.picture_as_pdf_outlined, 'PDF', rows.isEmpty ? null : () => _export('pdf')),
      ]),
      const SizedBox(height: 6),
      // الأرقام في شريط رفيع بدل الكروت الكبيرة: الجدول ياخد أكبر مساحة ارتفاع
      _figuresStrip(allBought, allDebt, debtCount),
      const SizedBox(height: 6),
      Expanded(child: Card(child: AlTable(
        cols: cols,
        numbered: true,
        rows: [for (final p in rows) _cells(p, narrow: narrow, debtFirst: debtFirst)],
        rowKeys: [for (final p in rows) Key('party-${p['id']}')],
        selectedIndex: st == null ? -1 : rows.indexWhere((p) => p['id'] == st!['party']['id']),
        onTap: (i) => _open(rows[i]['id'] as int),
        emptyText: tab == 'installment' ? 'مفيش عملاء تقسيط.' : (tab == 'due' ? 'مفيش عملاء عليهم باقي.' : (tab == 'paid' ? 'مفيش عملاء مسددين.' : 'مفيش $kindWord بالاسم ده.')),
        footer: footer,
      ))),
    ]);
  }

  /// تاب مضغوط في شريط الأدوات: نفس التابات القديمة بمساحة أقل.
  Widget _chip(String keyName, String label, bool selected, VoidCallback onTap) => Padding(
    padding: const EdgeInsetsDirectional.only(end: 4),
    child: ChoiceChip(key: Key(keyName), label: Text(label, style: const TextStyle(fontSize: 12)), selected: selected,
      onSelected: (_) => onTap(), visualDensity: VisualDensity.compact, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      labelPadding: const EdgeInsets.symmetric(horizontal: 4), padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0)),
  );

  /// تصدير في شريط الأدوات: أيقونة صغيرة واسمها في التلميح.
  Widget _exportBtn(String keyName, IconData icon, String label, VoidCallback? onTap) => Tooltip(message: label,
    child: IconButton(key: Key(keyName), onPressed: onTap, icon: Icon(icon, size: 18), visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.all(4), constraints: const BoxConstraints(minWidth: 30, minHeight: 30)));

  /// شريط الأرقام: مبيعات العملاء والمديونية وعدد اللي عليهم فلوس في سطر رفيع.
  Widget _figuresStrip(int allBought, int allDebt, int debtCount) {
    Widget figure(String keyName, String label, String value, Tone? tone) => Expanded(child: Row(key: Key(keyName), mainAxisSize: MainAxisSize.min, children: [
      Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: mutedText(context)))),
      const SizedBox(width: 5),
      Text(value, maxLines: 1, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800,
        color: tone == null ? Theme.of(context).colorScheme.onSurface : toneColorOf(context, tone), fontFeatures: const [FontFeature.tabularFigures()])),
    ]));
    final divider = Container(width: 1, height: 16, margin: const EdgeInsets.symmetric(horizontal: 8), color: Theme.of(context).dividerColor);
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(color: headBg(context), borderRadius: BorderRadius.circular(8)),
      child: Row(children: [
        figure('statBought', isSupplier ? 'مشترياتنا منهم' : 'مبيعات العملاء', fmtMoney(allBought), allBought > 0 ? Tone.ok : null),
        divider,
        figure('statDebt', isSupplier ? 'اللي علينا' : 'المديونية', fmtMoney(allDebt), allDebt > 0 ? (isSupplier ? Tone.warn : Tone.bad) : Tone.ok),
        divider,
        figure('statDebtCount', isSupplier ? 'موردين ليهم فلوس' : 'عليهم فلوس', '$debtCount', debtCount > 0 ? Tone.warn : Tone.ok),
      ]),
    );
  }

  TextStyle get _totalStyle => TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: headFg(context));

  List<Widget> _cells(dynamic p, {required bool narrow, required bool debtFirst}) {
    final debt = balances[p['id']] ?? 0;
    final plan = plans[p['id']];
    final late = (plan?['lateCount'] as int? ?? 0) > 0;
    final bought = ((p['purchasesPiasters'] as num?) ?? 0).toInt();
    final owes = debt > 0;
    final phoneLine = '${p['phone'] ?? ''}${(p['discountPct'] as int? ?? 0) > 0 ? '  -  خصم ${p['discountPct']}%' : ''}';
    final name = Tooltip(message: '${p['name']}${phoneLine.isEmpty ? '' : '\n$phoneLine'}', waitDuration: const Duration(milliseconds: 400),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${p['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        Text(phoneLine, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: mutedText(context))),
      ]));
    final boughtCell = MoneyCell(fmtMoney(bought));
    // الطرف اللي ليه رصيد عندنا (مدفوع زيادة أو دفعة لمورد): مش دين علينا، فبيبان في سطر تحت الصفر
    final credit = debt < 0 ? -debt : 0;
    final debtCell = credit > 0
        ? Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
            MoneyCell('0.00', key: Key('partyBalance-${p['id']}'), bold: true, tone: Tone.ok, size: 13),
            Text('رصيد له عندنا ${fmtMoney(credit)}', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: toneColorOf(context, Tone.ok))),
          ])
        : MoneyCell(fmtMoney(debt), key: Key('partyBalance-${p['id']}'), bold: true, tone: owes ? Tone.bad : Tone.ok);
    final status = Center(child: tab == 'installment' && plan != null
        ? StatusBadge(late ? 'متأخر' : 'لسه', late ? Tone.bad : Tone.ok, dense: true)
        : credit > 0
            ? StatusBadge('له عندنا', Tone.ok, dense: true)
            : StatusBadge(owes ? (isSupplier ? 'لينا' : 'عليه') : 'مسدد', owes ? Tone.bad : Tone.ok, dense: true));
    if (narrow) return [name, debtFirst ? debtCell : boughtCell];
    if (tab == 'installment') {
      final next = plan?['nextDueAt'];
      final nextCell = Center(child: next == null
          ? const Text('—')
          : Column(key: Key('partyNext-${p['id']}'), mainAxisAlignment: MainAxisAlignment.center, children: [
              Text('${'$next'.substring(5, 10)}', style: TextStyle(fontSize: 12, color: late ? toneColorOf(context, Tone.bad) : mutedText(context))),
              Text(fmtMoney(((plan['nextPiasters'] as num?) ?? 0).toInt()), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: late ? toneColorOf(context, Tone.bad) : null)),
            ]));
      return [name, nextCell, debtCell, status];
    }
    return debtFirst ? [name, debtCell, boughtCell, status] : [name, boughtCell, debtCell, status];
  }

  static String _dayText(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  /// تاريخ الزرار: يوم/شهر، والسنة بس لو مش السنة الحالية — عشان شريط الأزرار يفضل سطر واحد.
  static String _barDate(DateTime d) => d.year == DateTime.now().year
      ? '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${(d.year % 100).toString().padLeft(2, '0')}';
  static String _shownDate(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  String get _periodQuery {
    final q = <String>[];
    if (from != null) q.add('from=${_dayText(from!)}');
    if (to != null) q.add('to=${_dayText(to!)}');
    return q.isEmpty ? '' : '?${q.join('&')}';
  }
  String get _periodText => 'من ${from == null ? 'أول الحركات' : _shownDate(from!)} إلى ${to == null ? 'النهارده' : _shownDate(to!)}';

  Future<void> _pickStatementDate(bool isFrom) async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: (isFrom ? from : to) ?? now,
      firstDate: DateTime(2020), lastDate: DateTime(now.year + 1));
    if (d == null || st == null) return;
    setState(() {
      if (isFrom) { from = d; if (to != null && d.isAfter(to!)) to = d; }
      else { to = d; if (from != null && d.isBefore(from!)) from = d; }
    });
    await _open(st!['party']['id'] as int);
  }

  Future<void> _clearPeriod() async {
    if (st == null) return;
    setState(() { from = null; to = null; });
    await _open(st!['party']['id'] as int);
  }

  /// كشف الحساب على ورق: نفس أرقام الشاشة، مش محسوبة تاني.
  Future<void> _printStatement() async {
    final s = st;
    if (s == null) return;
    final supplier = s['party']['kind'] == 'SUPPLIER';
    final ledger = (s['ledger'] as List?) ?? const [];
    final rows = statementPdfRows(ledger);
    final pp = await PrintPrefs.load();
    if (!mounted) return;
    try {
      await printSheet('statement-${s['party']['id']}', () => buildStatementPdf(shop: shopName, logo: decodeLogo(logo),
        title: supplier ? 'كشف حساب مورد' : 'كشف حساب عميل', partyName: '${s['party']['name']}',
        phone: '${s['party']['phone'] ?? ''}', period: _periodText,
        openingPiasters: ((s['openingBalancePiasters'] as num?) ?? 0).toInt(),
        rows: rows, closingPiasters: ((s['closingBalancePiasters'] as num?) ?? 0).toInt(),
        paperKind: pp.paperKind == 'A5' ? 'A5' : 'A4'));
    } catch (_) {
      if (mounted) toast(context, 'تعذرت الطباعة. تأكد من الطابعة وجرّب تاني.', error: true);
    }
  }

  Widget _ledgerRowNarrow(dynamic m, int i, bool supplier, Map? Function(int) entryOf) {
    final reversed = m['reversed'] == true;
    final debit = ((m['debitPiasters'] as num?) ?? 0).toInt();
    final credit = ((m['creditPiasters'] as num?) ?? 0).toInt();
    final balance = ((m['balancePiasters'] as num?) ?? 0).toInt();
    final strike = reversed ? const TextStyle(decoration: TextDecoration.lineThrough) : null;
    final entry = m['source'] == 'ENTRY' ? entryOf(((m['entryId'] as num?) ?? 0).toInt()) : null;
    final canReverse = entry != null && !reversed &&
      (entry['kind'] == 'PAYMENT' || entry['kind'] == 'OPENING' || entry['kind'] == 'SUPPLIER_REFUND' || (entry['kind'] == 'PURCHASE' && entry['manual'] == true));
    return Container(
      key: Key('ledger-$i'),
      color: rowBg(context, i),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          SizedBox(width: 22, child: Text('${i + 1}', style: TextStyle(fontSize: 11, color: faintText(context)))),
          Expanded(child: Text('${m['label']}', maxLines: 2, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600).merge(strike))),
          if (reversed) ...[const StatusBadge('معكوسة', Tone.mute, dense: true), const SizedBox(width: 6)],
          Text(fmtMoney(balance), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800,
            color: balance == 0 ? null : toneColorOf(context, balance > 0 ? (supplier ? Tone.warn : Tone.bad) : Tone.ok),
            fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
        const SizedBox(height: 2),
        Wrap(spacing: 10, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(_shortWhen(m['at']).replaceAll('\n', ' '), style: TextStyle(fontSize: 11, color: mutedText(context))),
          if (debit != 0) Text('مدين ${fmtMoney(debit)}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: toneColorOf(context, Tone.bad)).merge(strike)),
          if (credit != 0) Text('دائن ${fmtMoney(credit)}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: toneColorOf(context, Tone.ok)).merge(strike)),
          if (canReverse) Tooltip(message: entry['kind'] == 'PAYMENT' ? 'عكس الدفعة' : entry['kind'] == 'PURCHASE' ? 'عكس البضاعة' : entry['kind'] == 'OPENING' ? 'عكس الرصيد' : 'عكس المبلغ',
            child: TextButton.icon(key: Key('reverse-${entry['id']}'), onPressed: () => _reverse(st!['party']['id'] as int, entry),
              style: _barText,
              icon: const Icon(Icons.undo, size: 15),
              label: Text(entry['kind'] == 'PAYMENT' ? 'عكس الدفعة' : entry['kind'] == 'PURCHASE' ? 'عكس البضاعة' : entry['kind'] == 'OPENING' ? 'عكس الرصيد' : 'عكس المبلغ',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)))),
        ]),
        if ('${m['note'] ?? ''}'.trim().isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2),
          child: Text('${m['note']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: mutedText(context)))),
      ]),
    );
  }

  static String _shortWhen(dynamic at) {
    final d = DateTime.tryParse('${at ?? ''}');
    if (d == null) return '${at ?? ''}';
    final l = d.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(l.day)}/${two(l.month)}/${l.year}\n${two(l.hour)}:${two(l.minute)}';
  }

  /// رصيد أول المدة أو آخرها: رقم واحد كبير مع كلمة تقول معناه، مش إشارة سالب على الشاشة.
  Widget _balanceBanner(String label, int value, {required bool supplier, required String keyName, bool strong = false}) {
    final fg = strong ? headFg(context) : null;
    return Container(
      key: Key(keyName),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(color: strong ? headBg(context) : Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8)),
      child: Row(children: [
        Expanded(child: Text(label, style: TextStyle(fontSize: strong ? 15 : 14, fontWeight: FontWeight.w700, color: fg))),
        Text(fmtMoney(value.abs()), style: TextStyle(fontSize: strong ? 18 : 15, fontWeight: FontWeight.w800, color: fg,
          fontFeatures: const [FontFeature.tabularFigures()])),
        const SizedBox(width: 8),
        StatusBadge(value > 0 ? (supplier ? 'علينا' : 'عليه') : value < 0 ? (supplier ? 'لينا عنده' : 'ليه عندنا') : 'مسدد',
          value == 0 ? Tone.ok : (supplier ? Tone.warn : Tone.bad), dense: true),
      ]),
    );
  }

  Widget _statement({required bool narrow}) {
    final s = st;
    if (s == null) {
      return const Center(child: Padding(padding: EdgeInsets.all(24),
        child: Text('اختار حساب من القايمة أو اعمل حساب جديد. الحسابات اختيارية والبيع النقدي مش محتاجها.', textAlign: TextAlign.center)));
    }
    final supplier = s['party']['kind'] == 'SUPPLIER';
    final owed = (s['remainingPiasters'] as num?)?.toInt() ?? 0;
    final ledger = (s['ledger'] as List?) ?? const [];
    final opening = (s['openingBalancePiasters'] as num?)?.toInt() ?? 0;
    final closing = (s['closingBalancePiasters'] as num?)?.toInt() ?? 0;
    final entries = (s['entries'] as List?) ?? const [];
    // الأرقام اللي فوق لازم تتجمع: اشترى (+ رصيد افتتاحي للعميل) − دفع = المتبقي، فبنقول لو المشتريات بعد المرتجعات
    final hasReturns = ledger.any((m) => m['kind'] == 'SALE_RETURN' || m['kind'] == 'PURCHASE_RETURN');
    final openingPiasters = (s['entries'] as List? ?? const []).where((e) => e['kind'] == 'OPENING' || e['kind'] == 'OPENING_REVERSAL')
      .fold<int>(0, (a, e) => a + (e['kind'] == 'OPENING' ? 1 : -1) * ((e['amountPiasters'] as num?) ?? 0).toInt());
    // الكشف صفحة لوحده على الشاشات المتوسطة: بنحدد عرضه عشان ما يتمطش على العرض كله
    return Align(alignment: AlignmentDirectional.topStart, child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 980),
      child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (narrow) Row(children: [
        IconButton(key: const Key('partyBack'), onPressed: () => setState(() => st = null), icon: const Icon(Icons.arrow_forward)),
        const Text('رجوع للقايمة', style: TextStyle(fontWeight: FontWeight.w600)),
      ]),
      Text('${s['party']['name']}', style: Theme.of(context).textTheme.headlineSmall),
      if ('${s['party']['phone'] ?? ''}'.trim().isNotEmpty)
        Text('تليفون: ${s['party']['phone']}', style: TextStyle(fontSize: 13, color: mutedText(context))),
      const SizedBox(height: 8),
      _statementLine(supplier ? (hasReturns ? 'اشتريناه (بعد المرتجعات)' : 'اشتريناه') : (hasReturns ? 'اشترى (بعد المرتجعات)' : 'اشترى'), fmtMoney(s['boughtPiasters'] ?? 0)),
      if (!supplier && openingPiasters != 0) _statementLine('رصيد افتتاحي من البرنامج القديم', fmtMoney(openingPiasters)),
      _statementLine(supplier ? 'دفعنا' : 'دفع', fmtMoney(s['paidPiasters'] ?? 0), tone: Tone.ok),
      Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [
        Expanded(child: Text(owed < 0 ? (supplier ? 'لينا عنده' : 'ليه عندنا') : '${supplier ? 'علينا' : 'عليه'} (المتبقي)', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
        Text(fmtMoney(owed.abs()), key: const Key('remaining'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 19,
          color: owed > 0 ? Brand.danger : Brand.ok, fontFeatures: const [FontFeature.tabularFigures()])),
        const SizedBox(width: 8),
        StatusBadge(owed > 0 ? (supplier ? 'لينا' : 'عليه') : owed < 0 ? (supplier ? 'لينا عنده' : 'عليه عندنا') : 'مسدد', owed > 0 ? Tone.bad : Tone.ok),
      ])),
      // شريط أدوات واحد مضغوط: كل أزرار الكشف في سطر، وبيتزحلق أفقيًا على الشاشة الضيقة.
      // نفس الشكل للعميل والمورّد — الفرق بس في اسم الزرار.
      SizedBox(height: 34, child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
        FilledButton(key: const Key('payEntry'), onPressed: () => _entry('PAYMENT'), style: _barFilled,
          child: Text(supplier ? 'دفعنا للمورّد' : 'العميل دفع')),
        if (supplier) ...[
          const SizedBox(width: 6),
          OutlinedButton(key: const Key('purchaseEntry'), onPressed: () => _entry('PURCHASE'), style: _barOutlined, child: const Text('بضاعة اتسلمت (آجل)')),
          const SizedBox(width: 6),
          OutlinedButton(key: const Key('refundEntry'), onPressed: () => _entry('SUPPLIER_REFUND'), style: _barOutlined, child: const Text('مبلغ مسترد من المورّد')),
        ],
        if (!supplier) ...[
          const SizedBox(width: 6),
          OutlinedButton(key: const Key('openingEntry'), onPressed: () => _entry('OPENING'), style: _barOutlined, child: const Text('رصيد افتتاحي')),
        ],
        const SizedBox(width: 6),
        OutlinedButton.icon(key: const Key('editParty'), onPressed: _edit, style: _barOutlined,
          icon: const Icon(Icons.edit_outlined, size: 15), label: const Text('تعديل')),
        const SizedBox(width: 10),
        // المدة: اليوم اللي في «من» واليوم اللي في «إلى» داخلين، مش بره
        OutlinedButton.icon(key: const Key('statementFrom'), onPressed: () => _pickStatementDate(true), style: _barOutlined,
          icon: const Icon(Icons.event, size: 15), label: Text(from == null ? 'من أول الحركات' : 'من ${_barDate(from!)}')),
        const SizedBox(width: 6),
        OutlinedButton.icon(key: const Key('statementTo'), onPressed: () => _pickStatementDate(false), style: _barOutlined,
          icon: const Icon(Icons.event, size: 15), label: Text(to == null ? 'لحد النهارده' : 'إلى ${_barDate(to!)}')),
        if (from != null || to != null) ...[
          const SizedBox(width: 6),
          TextButton.icon(key: const Key('statementClear'), onPressed: _clearPeriod, style: _barText,
            icon: const Icon(Icons.close, size: 15), label: const Text('كل المدة')),
        ],
        const SizedBox(width: 10),
        FilledButton.icon(key: const Key('statementPrint'), onPressed: _printStatement, style: _barFilled,
          icon: const Icon(Icons.print_outlined, size: 15), label: const Text('طباعة PDF')),
      ]))),
      const SizedBox(height: 8),
      // فواتير العميل الأول، وبعدها تفصيل التقسيط، وبعدهم دفتر الحركات
      if (!supplier) _invoicesTable((s['invoices'] as List?) ?? const []),
      if (!supplier && (s['party']['discountPct'] as int? ?? 0) > 0) Text('خصم ثابت: ${s['party']['discountPct']}% (بيتحسب لوحده في شاشة البيع)', key: const Key('partyDiscountLine'), style: const TextStyle(fontWeight: FontWeight.bold)),
      if (!supplier) _loyaltyBlock(s),
      if (!supplier) KeyedSubtree(key: _instKey, child: _instalmentsBlock()),
      const SizedBox(height: 8),

      _balanceBanner('رصيد أول المدة', opening, supplier: supplier, keyName: 'openingBalance'),
      const SizedBox(height: 6),
      _ledgerTable(ledger, entries: entries, supplier: supplier, narrow: narrow),
      if (ledger.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(
        'مدين = زوّد اللي على الطرف، دائن = قلّله، والرصيد بيتجمع حركة ورا حركة من أول المدة. '
        'الرصيد بالسالب يعني ${supplier ? 'فلوسنا عنده' : 'فلوسه عندنا'}.',
        key: const Key('ledgerHint'), style: TextStyle(fontSize: 11, color: mutedText(context)))),
      const SizedBox(height: 6),
      _balanceBanner('رصيد آخر المدة', closing, supplier: supplier, keyName: 'closingBalance', strong: true),
      if ((from != null || to != null) && closing != owed) Padding(padding: const EdgeInsets.only(top: 6), child: Text(
        'المتبقي على الحساب النهارده: ${fmtMoney(owed.abs())} ${owed > 0 ? (supplier ? 'علينا' : 'عليه') : owed < 0 ? (supplier ? 'لينا عنده' : 'ليه عندنا') : ''}. '
        'الفرق لأن الكشف واقف عند ${to == null ? 'النهارده' : _shownDate(to!)}، وفيه حركات بعد كده.',
        key: const Key('currentRemaining'), style: TextStyle(fontSize: 12, color: mutedText(context)))),
      if (ledger.isEmpty && opening == 0) Padding(padding: const EdgeInsets.symmetric(vertical: 10),
        child: Text('مفيش حركات على الحساب ده في المدة دي.', style: TextStyle(color: mutedText(context)))),
      if (isSupplier) ...[
        const Divider(),
        Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text('فواتير الشراء (${purchases.length})', style: const TextStyle(fontWeight: FontWeight.bold))),
        for (final p in purchases) ListTile(dense: true, key: Key('supPurchase-${p['number']}'),
          leading: Icon(p['status'] == 'VOID' ? Icons.block : Icons.inventory_outlined, size: 18,
            color: p['status'] == 'VOID' ? Brand.mute : Brand.navy),
          title: Text('فاتورة شراء ${fmtInvNo(p['number'])}  ${fmtMoney(p['totalPiasters'])}'),
          subtitle: Row(children: [
            StatusBadge(p['status'] == 'VOID' ? 'ملغاة' : (p['status'] == 'RETURNED' ? 'مرتجعة' : 'نافذة'),
              p['status'] == 'VOID' ? Tone.mute : (p['status'] == 'RETURNED' ? Tone.warn : Tone.ok),
              dense: true),
            const SizedBox(width: 6),
            Text(fmtWhen(p['at']), style: const TextStyle(fontSize: 12)),
          ])),
      ],
    ]))));
  }

  /// كشف الحساب نفسه: الحركة وتاريخها، مدين، دائن، والرصيد بعدها. الأقدم فوق، والرصيد بيتجمع لتحت.
  Widget _ledgerTable(List ledger, {required List entries, required bool supplier, required bool narrow}) {
    final head = TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: headFg(context));
    Widget cell(String text, {double? width, int flex = 2, TextAlign align = TextAlign.center, TextStyle? style}) => width != null
        ? SizedBox(width: width, child: Text(text, textAlign: align, maxLines: 2, overflow: TextOverflow.ellipsis, style: style))
        : Expanded(flex: flex, child: Text(text, textAlign: align, maxLines: 2, overflow: TextOverflow.ellipsis, style: style));
    Map? entryOf(int id) {
      for (final e in entries) { if (e['id'] == id) return e as Map; }
      return null;
    }
    // على الموبايل العمود الخمسة بيتزنق ويقطع الأرقام: الحركة بتتقرا سطرين - البيان والرصيد، وتحته التاريخ والمدين والدائن
    if (narrow) {
      return Container(
        decoration: BoxDecoration(border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(8)),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          Container(height: 34, color: headBg(context), padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(children: [Text('الحركات (${ledger.length})', style: head), const Spacer(),
              Text('الرصيد بعد كل حركة', style: TextStyle(fontSize: 11, color: headFg(context)))])),
          if (ledger.isEmpty)
            Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Text('مفيش حركات في المدة دي.', style: TextStyle(fontSize: 13, color: mutedText(context))))
          else
            for (var i = 0; i < ledger.length; i++) _ledgerRowNarrow(ledger[i], i, supplier, entryOf),
        ]),
      );
    }
    return Container(
      decoration: BoxDecoration(border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(8)),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        Container(height: 38, color: headBg(context), padding: const EdgeInsets.symmetric(horizontal: 8), child: Row(children: [
          const SizedBox(width: 28, child: Text('#', textAlign: TextAlign.center, style: TextStyle(fontSize: 12))),
          cell('التاريخ', width: 74, style: head),
          Expanded(flex: 7, child: Text('البيان', style: head)),
          cell('مدين', style: head),
          cell('دائن', style: head),
          cell('الرصيد', style: head),
          const SizedBox(width: 34),
        ])),
        if (ledger.isEmpty)
          Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Text('مفيش حركات في المدة دي.', style: TextStyle(fontSize: 13, color: mutedText(context))))
        else
          for (var i = 0; i < ledger.length; i++) _ledgerRow(ledger[i], i, supplier, entryOf),
      ]),
    );
  }

  Widget _ledgerRow(dynamic m, int i, bool supplier, Map? Function(int) entryOf) {
    final reversed = m['reversed'] == true;
    final debit = ((m['debitPiasters'] as num?) ?? 0).toInt();
    final credit = ((m['creditPiasters'] as num?) ?? 0).toInt();
    final balance = ((m['balancePiasters'] as num?) ?? 0).toInt();
    final strike = reversed ? const TextStyle(decoration: TextDecoration.lineThrough) : null;
    final entry = m['source'] == 'ENTRY' ? entryOf(((m['entryId'] as num?) ?? 0).toInt()) : null;
    final canReverse = entry != null && !reversed &&
      (entry['kind'] == 'PAYMENT' || entry['kind'] == 'OPENING' || entry['kind'] == 'SUPPLIER_REFUND' || (entry['kind'] == 'PURCHASE' && entry['manual'] == true));
    Widget moneyCell(int v, {Tone? tone}) => Expanded(flex: 2, child: Text(v == 0 ? '—' : fmtMoney(v), textAlign: TextAlign.center, maxLines: 1,
      overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600,
        color: v == 0 ? faintText(context) : toneColorOf(context, tone ?? Tone.mute), fontFeatures: const [FontFeature.tabularFigures()]).merge(strike)));
    return Container(
      key: Key('ledger-$i'),
      color: rowBg(context, i),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        SizedBox(width: 28, child: Text('${i + 1}', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: faintText(context)))),
        SizedBox(width: 74, child: Text(_shortWhen(m['at']), style: TextStyle(fontSize: 11, height: 1.25, color: mutedText(context), fontFeatures: const [FontFeature.tabularFigures()]))),
        Expanded(flex: 7, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Flexible(child: Text('${m['label']}', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600).merge(strike))),
            if (reversed) ...[const SizedBox(width: 6), const StatusBadge('معكوسة', Tone.mute, dense: true)],
          ]),
          if ('${m['note'] ?? ''}'.trim().isNotEmpty)
            Text('${m['note']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: mutedText(context))),
        ])),
        moneyCell(debit, tone: Tone.bad),
        moneyCell(credit, tone: Tone.ok),
        Expanded(flex: 2, child: Text(fmtMoney(balance), textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()],
            color: balance == 0 ? null : toneColorOf(context, balance > 0 ? (supplier ? Tone.warn : Tone.bad) : Tone.ok)))),
        SizedBox(width: 34, child: canReverse
          ? IconButton(key: Key('reverse-${entry['id']}'), tooltip: entry['kind'] == 'PAYMENT' ? 'عكس الدفعة' : entry['kind'] == 'PURCHASE' ? 'عكس البضاعة' : entry['kind'] == 'OPENING' ? 'عكس الرصيد' : 'عكس المبلغ',
              padding: EdgeInsets.zero, constraints: const BoxConstraints(),
              icon: const Icon(Icons.undo, size: 18), onPressed: () => _reverse(st!['party']['id'] as int, entry))
          : null),
      ]),
    );
  }


  /// أنماط شريط أدوات الكشف: أزرار صغيرة في سطر واحد.
  static final _barFilled = FilledButton.styleFrom(
    minimumSize: const Size(0, 30), padding: const EdgeInsets.symmetric(horizontal: 10), visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap);
  static final _barOutlined = OutlinedButton.styleFrom(
    minimumSize: const Size(0, 30), padding: const EdgeInsets.symmetric(horizontal: 10), visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap);
  static final _barText = TextButton.styleFrom(
    minimumSize: const Size(0, 30), padding: const EdgeInsets.symmetric(horizontal: 8), visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap);

  static String _day(dynamic iso) {
    final d = DateTime.tryParse('${iso ?? ''}');
    if (d == null) return '—';
    final l = d.toLocal();
    return '${l.year}-${l.month.toString().padLeft(2, '0')}-${l.day.toString().padLeft(2, '0')}';
  }

  /// الدوس على فاتورة آجلة بيختار تابها في قسم التقسيط وينزل عليه
  void _selectPlanForInvoice(int saleNumber) {
    final i = stPlans.indexWhere((p) => (p['saleNumber'] as num?)?.toInt() == saleNumber);
    if (i < 0) return;
    setState(() => stPlanTab = i);
    final ctx = _instKey.currentContext;
    if (ctx != null) Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 300), alignment: 0.05);
  }

  Widget _invFigure(String label, String value, {required String keyName, Tone? tone}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: TextStyle(fontSize: 11, color: mutedText(context))),
          Text(value, key: Key(keyName), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800,
            color: tone == null ? null : toneColorOf(context, tone), fontFeatures: const [FontFeature.tabularFigures()])),
        ]);

  /// فواتير العميل: كل فاتورة سطر — رقمها وتاريخها وإجماليها ومدفوعها ومتبقيها.
  /// الفاتورة الكاش مش على الحساب، فمكانها هنا مش في دفتر الحركات: عميل دفع كاش لازم يلاقي فاتورته.
  /// وفوق الجدول: المتبقي على الحساب، أقرب قسط جاي، والمتأخرات. وتحت الفاتورة الآجلة ملخص صغير بس —
  /// التفصيل الكامل (بنود الفاتورة وكل قسط) في قسم التقسيط تحت، مش في مكانين.
  Widget _invoicesTable(List invoices) {
    final rows = invoices.whereType<Map>().toList();
    if (rows.isEmpty) return const SizedBox.shrink();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final nextDue = DateTime.tryParse('${st?['nextDueAt'] ?? ''}');
    final nextMoney = ((st?['nextPiasters'] as num?) ?? 0).toInt();
    final lateCount = ((st?['lateCount'] as num?) ?? 0).toInt();
    final lateMoney = ((st?['latePiasters'] as num?) ?? 0).toInt();
    int daysLateOf(Map plan) {
      final late = ((plan['installments'] as List?) ?? const []).whereType<Map>()
          .where((i) => i['paidAt'] == null && i['status'] == 'LATE').toList();
      if (late.isEmpty) return 0;
      final d = DateTime.tryParse('${late.first['dueAt']}')?.toLocal();
      return d == null ? 0 : today.difference(DateTime(d.year, d.month, d.day)).inDays;
    }
    Widget cell(String t, {int flex = 2, TextAlign align = TextAlign.center, Color? color, bool bold = false}) =>
        Expanded(flex: flex, child: Text(t, textAlign: align, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: color, fontWeight: bold ? FontWeight.w700 : null,
            fontFeatures: const [FontFeature.tabularFigures()])));
    return Container(
      key: const Key('statementInvoices'),
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(8)),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        // اللي بيتقرا الأول: المتبقي على الحساب، أقرب قسط جاي، والمتأخر
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
          child: Wrap(spacing: 18, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            // المستحق: اللي حل ميعاده + القسط الجاي (نفس تعريف شاشة الأقساط بالظبط)
            _invFigure('المستحق الآن', fmtMoney(dueNowOfSummary(st).piasters), keyName: 'stmtDueNow'),
            _invFigure('الباقي كله', fmtMoney((st?['remainingPiasters'] as num?)?.toInt() ?? 0), keyName: 'stmtRemaining'),
            _invFigure('أقرب قسط جاي', nextDue == null ? '—' : '${_day(nextDue)} — ${fmtMoney(nextMoney)}', keyName: 'stmtNextInstalment'),
            if (lateCount > 0)
              _invFigure('متأخر', '$lateCount ${lateCount == 1 ? 'قسط' : 'أقساط'} — ${fmtMoney(lateMoney)}', keyName: 'stmtLate', tone: Tone.bad),
          ]),
        ),
        Container(height: 30, color: headBg(context), padding: const EdgeInsets.symmetric(horizontal: 8), child: Row(children: [
          cell('الفاتورة', flex: 4, align: TextAlign.start, color: headFg(context), bold: true),
          cell('التاريخ', flex: 3, color: headFg(context), bold: true),
          cell('الإجمالي', flex: 3, color: headFg(context), bold: true),
          cell('المدفوع', flex: 3, color: headFg(context), bold: true),
          cell('المتبقي', flex: 3, color: headFg(context), bold: true),
          cell('الأقساط', flex: 5, color: headFg(context), bold: true),
        ])),
        for (var i = 0; i < rows.length; i++) _invoiceRow(rows[i], i, daysLateOf),
      ]),
    );
  }

  Widget _invoiceRow(Map inv, int i, int Function(Map) daysLateOf) {
    final plan = inv['plan'] as Map?;
    final due = ((inv['remainingPiasters'] as num?) ?? 0).toInt();
    final inst = ((plan?['installments'] as List?) ?? const []).whereType<Map>().toList();
    final paid = inst.where((r) => r['paidAt'] != null).length;
    final late = plan == null ? 0 : daysLateOf(plan);
    final nextDue = plan?['nextDueAt'];
    final summary = plan == null ? 'كاش — مفيش أقساط'
        : '${inst.isEmpty ? 0 : paid} من ${inst.length} مدفوع · ${nextDue == null ? 'خلصت' : 'القسط الجاي ${_day(nextDue)}'}${late > 0 ? ' · متأخر $late يوم' : ''}';
    Widget cell(String t, {int flex = 2, TextAlign align = TextAlign.center, Color? color, bool bold = false}) =>
        Expanded(flex: flex, child: Text(t, textAlign: align, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: color, fontWeight: bold ? FontWeight.w700 : null,
            fontFeatures: const [FontFeature.tabularFigures()])));
    return InkWell(
      key: Key('stmtInvoice-${inv['number']}'),
      onTap: plan == null ? null : () => _selectPlanForInvoice((inv['number'] as num).toInt()),
      child: Container(
        color: rowBg(context, i),
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(children: [
          cell(fmtInvNo((inv['number'] as num).toInt()), flex: 4, align: TextAlign.start, bold: true),
          cell(_day(inv['at']), flex: 3),
          cell(fmtMoney(((inv['totalPiasters'] as num?) ?? 0).toInt()), flex: 3),
          cell(fmtMoney(((inv['paidPiasters'] as num?) ?? 0).toInt()), flex: 3, color: toneColorOf(context, Tone.ok)),
          cell(fmtMoney(due), flex: 3, bold: true, color: due > 0 ? toneColorOf(context, Tone.bad) : null),
          Expanded(flex: 5, child: Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: plan == null ? mutedText(context) : null,
              fontWeight: plan == null ? null : FontWeight.w600))),
        ]),
      ),
    );
  }

  /// التقسيط في كشف العميل: كل قسط بمبلغه واستحقاقه وسداده وحالته، وفوقهم ملخص واحد.
  /// الأرقام بتيجي من نفس مسار شاشة التقسيط (/installments) — مفيش حساب تاني هنا.
  /// قسم التقسيط: كل فاتورة آجلة بلوك لوحدها (بتاريخها وفاتورتها وأقساطها وحالتها)،
  /// وفوقهم إجمالي واحد ثابت بيجمع كل الخطط — مهما كان عدد الخطط.
  Widget _instalmentsBlock() {
    final plans = stPlans.whereType<Map>().toList();
    if (plans.isEmpty) return const SizedBox.shrink();
    final today = DateTime.now();

    List<Map> rowsOf(Map plan) => ((plan['installments'] as List?) ?? const []).cast<Map>().toList()
      ..sort((a, b) => (a['seq'] as int? ?? 0).compareTo(b['seq'] as int? ?? 0));

    // المبلغ والمتأخر بيتحسبوا من سطور الخطة نفسها، عشان الرقم اللي فوق يطابق الجدول اللي تحته بالظبط
    int unpaidMoney(Map plan) => rowsOf(plan).where((r) => r['paidAt'] == null)
        .fold<int>(0, (a, r) => a + ((r['amountPiasters'] as num?)?.toInt() ?? 0));
    int lateOf(Map plan) => rowsOf(plan).where((r) => r['paidAt'] == null && (r['late'] == true ||
        (DateTime.tryParse('${r['dueAt']}')?.isBefore(today) ?? false))).length;
    int unpaidRows(Map plan) => rowsOf(plan).where((r) => r['paidAt'] == null).length;
    int monthlyOf(Map plan) {
      final r = rowsOf(plan);
      return r.isEmpty ? 0 : ((r.first['amountPiasters'] as num?)?.toInt() ?? 0);
    }
    DateTime? paidAtOf(Map plan) {
      final ds = rowsOf(plan).where((r) => r['paidAt'] != null)
        .map((r) => DateTime.tryParse('${r['paidAt']}')).whereType<DateTime>().toList()..sort();
      return ds.isEmpty ? null : ds.last;
    }

    // «المستحق» اللي أحمد بيقراه: اللي حل ميعاده + القسط الجاي، من نفس السطور اللي تحت
    final dueNow = dueNowOfRows([for (final p in plans) ...rowsOf(p)]);
    final totalRemaining = plans.fold<int>(0, (a, p) => a + unpaidMoney(p));
    final totalLate = plans.fold<int>(0, (a, p) => a + lateOf(p));
    final totalUnpaidRows = plans.fold<int>(0, (a, p) => a + unpaidRows(p));
    final paidDates = plans.map(paidAtOf).whereType<DateTime>().toList()..sort();
    final accountRemaining = ((st?['remainingPiasters'] as num?) ?? 0).toInt();
    final single = plans.length == 1;
    // التاب الافتراضي: أول خطة فيها قسط متأخر، وإلا أحدث خطة (السيرفر بيرجعهم من الأحدث)
    final firstLate = plans.indexWhere((p) => lateOf(p) > 0);
    final fallback = firstLate >= 0 ? firstLate : 0;
    final selectedPlan = (stPlanTab != null && stPlanTab! >= 0 && stPlanTab! < plans.length) ? stPlanTab! : fallback;

    String day(dynamic iso) { final d = DateTime.tryParse('${iso ?? ''}'); return d == null ? '—' : '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}'; }

    Widget cell(String text, {int flex = 2, TextAlign align = TextAlign.center, Color? color, bool bold = false}) =>
        Expanded(flex: flex, child: Text(text, textAlign: align, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: color, fontWeight: bold ? FontWeight.w700 : null, fontFeatures: const [FontFeature.tabularFigures()])));

    // تاب الفاتورة: رقمها (٨ أرقام) وحالتها
    Widget planTab(int i) {
      final plan = plans[i];
      final late = lateOf(plan);
      final unpaid = unpaidRows(plan);
      final sel = i == selectedPlan;
      final status = unpaid == 0 ? 'مدفوع' : late > 0 ? 'فيه متأخر' : 'جاي';
      final tone = unpaid == 0 ? Tone.ok : late > 0 ? Tone.bad : Tone.mute;
      return InkWell(
        key: Key('instTab-$i'),
        onTap: () => setState(() => stPlanTab = i),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: sel ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.surface,
            border: Border.all(color: sel ? Theme.of(context).colorScheme.primary : Theme.of(context).dividerColor),
            borderRadius: BorderRadius.circular(8)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(plan['saleNumber'] == null ? 'خطة تقسيط' : 'فاتورة ${fmtInvNo((plan['saleNumber'] as num).toInt())}',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                color: sel ? Theme.of(context).colorScheme.onPrimary : null)),
            const SizedBox(width: 6),
            StatusBadge(status, tone, dense: true),
          ]),
        ),
      );
    }

    /// أصناف الفاتورة اللي الخطة اتعملت عليها: الصنف والكمية والسعر وإجمالي السطر.
    /// من نفس بيانات الفاتورة، وبسكرول صغير لو الأصناف كتير عشان ما يزحمش الأقساط.
    /// الحسبة هي حسبة البرنامج نفسها: الصنف الموزون سعره بالكيلو والكمية بالجرام،
    /// وخصم الفاتورة بيتخصم من مجموع الأصناف — عشان الرقم يطابق إجمالي الفاتورة بالقرش.
    Widget planItems(Map plan, int index) {
      final saleNo = (plan['saleNumber'] as num).toInt();
      final sale = stPlanSales[saleNo];
      if (sale == null) {
        return Padding(padding: const EdgeInsets.only(top: 4), child: Text('بيتحمّل أصناف الفاتورة…',
          key: Key('instItemsLoading-$index'), style: TextStyle(fontSize: 11, color: mutedText(context))));
      }
      final lines = ((sale['lines'] as List?) ?? const []);
      int lineTotal(Map l) {
        final price = (l['unitPricePiasters'] as num?)?.toInt() ?? 0;
        final qty = (l['qty'] as num?)?.toInt() ?? 0;
        // الصنف الموزون نوعه على الصنف نفسه، والكمية بالجرام والسعر بالكيلو
        final weighed = ((l['item'] as Map?)?['unitType'] ?? l['unitType']) == 'WEIGHT';
        final gross = weighed ? ((price * qty) / 1000).round() : price * qty;
        return gross - ((l['lineDiscountPiasters'] as num?)?.toInt() ?? 0);
      }
      final sum = lines.whereType<Map>().fold<int>(0, (a, l) => a + lineTotal(l));
      final invoiceDiscount = ((sale['discountPiasters'] as num?)?.toInt() ?? 0);
      final invoiceTotal = ((plan['totalPiasters'] as num?)?.toInt() ?? 0);
      final net = sum - invoiceDiscount;
      Widget cell(String text, {int flex = 2, TextAlign align = TextAlign.center, Color? color, bool bold = false}) =>
          Expanded(flex: flex, child: Text(text, textAlign: align, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: color, fontWeight: bold ? FontWeight.w700 : null,
              fontFeatures: const [FontFeature.tabularFigures()])));
      return Container(
        key: Key('instItems-$index'),
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(6)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text('أصناف الفاتورة ${fmtInvNo(saleNo)} (${lines.length})', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
            const Spacer(),
            Text('إجمالي الأصناف ${fmtMoney(sum)}', key: Key('instItemsTotal-$index'),
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
                color: net == invoiceTotal ? Brand.ok : Brand.danger, fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
          if (invoiceDiscount != 0)
            Row(children: [
              const Spacer(),
              Text('خصم الفاتورة ${fmtMoney(invoiceDiscount)}', key: Key('instItemsDiscount-$index'),
                style: TextStyle(fontSize: 11, color: mutedText(context), fontFeatures: const [FontFeature.tabularFigures()])),
              const SizedBox(width: 6),
              Text('= ${fmtMoney(net)}', key: Key('instItemsNet-$index'),
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
                  color: net == invoiceTotal ? Brand.ok : Brand.danger, fontFeatures: const [FontFeature.tabularFigures()])),
            ]),
          if (lines.isNotEmpty) ...[
            const SizedBox(height: 2),
            Container(height: 20, color: headBg(context), padding: const EdgeInsets.symmetric(horizontal: 4), child: Row(children: [
              cell('الصنف', flex: 5, align: TextAlign.start, color: headFg(context), bold: true),
              cell('الكمية', flex: 2, color: headFg(context), bold: true),
              cell('السعر', flex: 3, color: headFg(context), bold: true),
              cell('الإجمالي', flex: 3, color: headFg(context), bold: true),
            ])),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 66),
              child: SingleChildScrollView(child: Column(children: [
                for (var i = 0; i < lines.length; i++)
                  Container(
                    key: Key('instItem-$index-$i'),
                    height: 22, padding: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: 0.4)))),
                    child: Row(children: [
                      cell('${(lines[i] as Map)['item']?['name'] ?? 'صنف'}', flex: 5, align: TextAlign.start),
                      cell('${(lines[i] as Map)['qty'] ?? 0}${(lines[i] as Map)['unitName'] == null ? '' : ' ${(lines[i] as Map)['unitName']}'}', flex: 2),
                      cell(fmtMoney(((lines[i] as Map)['unitPricePiasters'] as num?)?.toInt() ?? 0), flex: 3),
                      cell(fmtMoney(lineTotal(lines[i] as Map)), flex: 3, bold: true),
                    ]),
                  ),
              ])),
            ),
          ],
        ]),
      );
    }

    // بلوك خطة واحدة: فاتورتها وتاريخها وحالتها، وتحتها أقساطها
    Widget planBlock(Map plan, int index) {
      final rows = rowsOf(plan);
      final late = lateOf(plan);
      final unpaid = unpaidRows(plan);
      final monthly = monthlyOf(plan);
      final total = ((plan['totalPiasters'] as num?)?.toInt() ?? 0);
      return Container(
        key: Key('instPlan-$index'),
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, border: Border.all(color: Theme.of(context).dividerColor),
          borderRadius: BorderRadius.circular(8)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text(plan['saleNumber'] == null ? 'خطة تقسيط' : 'فاتورة ${fmtInvNo((plan['saleNumber'] as num).toInt())}',
              key: Key('instPlanNo-$index'),
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
            if (plan['at'] != null) ...[
              const SizedBox(width: 8),
              Text(day(plan['at']), style: TextStyle(fontSize: 12, color: mutedText(context))),
            ],
            const Spacer(),
            StatusBadge(unpaid == 0 ? 'خلصت' : late > 0 ? '$late متأخر' : 'منتظم', unpaid == 0 ? Tone.ok : late > 0 ? Tone.bad : Tone.ok, dense: true),
          ]),
          const SizedBox(height: 2),
          Wrap(spacing: 12, runSpacing: 2, children: [
            Text('القسط الشهري ${fmtMoney(monthly)}', key: Key('instPlanMonthly-$index'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            Text('فاضل ${unpaid} من ${rows.length}', style: TextStyle(fontSize: 12, color: mutedText(context))),
            Text('المتبقي ${fmtMoney(unpaidMoney(plan))}', key: Key('instPlanRemaining-$index'),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: unpaidMoney(plan) > 0 ? Brand.danger : Brand.ok)),
            if (total > 0) Text('إجمالي الفاتورة ${fmtMoney(total)}', style: TextStyle(fontSize: 11, color: mutedText(context))),
          ]),
          if ((plan['saleNumber'] as num?) != null) planItems(plan, index),
          const SizedBox(height: 4),
          Container(height: 24, padding: const EdgeInsets.symmetric(horizontal: 6), decoration: BoxDecoration(color: headBg(context), borderRadius: BorderRadius.circular(6)),
            child: Row(children: [
              cell('#', flex: 1, color: headFg(context), bold: true),
              cell('المبلغ', flex: 3, color: headFg(context), bold: true),
              cell('الاستحقاق', flex: 3, color: headFg(context), bold: true),
              cell('اتدفع في', flex: 3, color: headFg(context), bold: true),
              cell('الحالة', flex: 2, color: headFg(context), bold: true),
            ])),
          for (final r in rows) Container(
            key: Key(single ? 'instRow-${r['seq']}' : 'instRow-$index-${r['seq']}'),
            height: 26, padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: 0.5)))),
            child: Row(children: [
              cell('${r['seq']}', flex: 1),
              cell(fmtMoney((r['amountPiasters'] as num?)?.toInt() ?? 0), flex: 3, bold: true),
              cell(day(r['dueAt']), flex: 3),
              cell(day(r['paidAt']), flex: 3, color: r['paidAt'] == null ? mutedText(context) : Brand.ok),
              Expanded(flex: 2, child: Center(child: r['paidAt'] != null
                ? const StatusBadge('مدفوع', Tone.ok, dense: true)
                : (r['status'] == 'LATE' || r['late'] == true || (DateTime.tryParse('${r['dueAt']}')?.isBefore(today) ?? false))
                  ? const StatusBadge('متأخر', Tone.bad, dense: true)
                  : const StatusBadge('مستحق', Tone.mute, dense: true))),
            ])),
        ]),
      );
    }

    return Container(
      key: const Key('instalmentsBlock'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // الإجمالي ثابت فوق: مش بيتحرك مع سكرول الخطط
        Row(children: [
          const Text('التقسيط', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
          const SizedBox(width: 8),
          if (!single) StatusBadge('${plans.length} خطط', Tone.mute, dense: true),
          const SizedBox(width: 6),
          if (totalUnpaidRows > 0) StatusBadge(totalLate > 0 ? 'فيه $totalLate متأخر' : 'منتظم', totalLate > 0 ? Tone.bad : Tone.ok, dense: true)
          else const StatusBadge('خلصت', Tone.ok, dense: true),
        ]),
        const SizedBox(height: 6),
        // العنوان: المستحق على العميل دلوقتي — اللي حل ميعاده + القسط الجاي. الرقم اللي تحته هو الباقي كله.
        Container(
          key: const Key('instDueNow'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: dueNow.empty ? Theme.of(context).dividerColor : Brand.danger.withValues(alpha: 0.5)),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Expanded(child: Text('المستحق الآن', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800,
              color: dueNow.empty ? null : Brand.danger))),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(fmtMoney(dueNow.piasters), key: const Key('instDueNowMoney'),
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: dueNow.empty ? Brand.ok : Brand.danger)),
              Text(dueNowCaption(dueNow), key: const Key('instDueNowCaption'),
                style: TextStyle(fontSize: 11, color: mutedText(context))),
            ]),
          ]),
        ),
        const SizedBox(height: 6),
        Wrap(spacing: 14, runSpacing: 4, children: [
          if (single) Text('القسط الشهري ${fmtMoney(monthlyOf(plans.first))}',
            key: const Key('instMonthly'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          Text('آخر قسط اتدفع ${paidDates.isEmpty ? '—' : '${paidDates.last.year}-${paidDates.last.month.toString().padLeft(2, '0')}-${paidDates.last.day.toString().padLeft(2, '0')}'}',
            key: const Key('instLastPaid'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          Text('فاضل $totalUnpaidRows ${totalUnpaidRows == 1 ? 'قسط' : 'أقساط'}', key: const Key('instRemainingMonths'),
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          Text(single ? 'الباقي كله من التقسيط ${fmtMoney(totalRemaining)}' : 'الباقي كله في كل الخطط ${fmtMoney(totalRemaining)}',
            key: const Key('instRemainingMoney'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
              color: totalRemaining > 0 ? Brand.danger : Brand.ok)),
          if (!single) Text('متأخر $totalLate', key: const Key('instLateCount'),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: totalLate > 0 ? Brand.danger : Brand.ok)),
          // لو حساب العميل فيه أكتر من الخطط (رصيد افتتاحي أو فواتير نقدي) بنقولها صريحة
          if (accountRemaining != totalRemaining)
            Text('الحساب كله ${fmtMoney(accountRemaining)}', key: const Key('instAccountRemaining'), style: TextStyle(fontSize: 11, color: mutedText(context))),
        ]),
        // تاب لكل فاتورة آجلة: رقمها وحالتها. اختيار تاب بيعرض أقساط الفاتورة دي بس،
        // والإجمالي فوق ثابت ما بيتأثرش بالتاب المختار.
        if (!single) ...[
          SizedBox(height: 32, child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
            for (var i = 0; i < plans.length; i++) Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: planTab(i)),
          ]))),
          const SizedBox(height: 2),
        ],
        planBlock(plans[selectedPlan], selectedPlan),
      ]),
    );
  }

  Widget _statementLine(String label, String value, {Tone? tone}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 14))),
          Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600,
            color: tone == null ? null : toneColor(tone), fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      );
}
