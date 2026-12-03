import 'dart:convert';

import 'package:flutter/material.dart';
import '../api.dart';
import '../exporter.dart';
import '../money.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';
import 'ui.dart';

/// Optional customer / supplier accounts: statement (bought, paid, remaining) and one small payment form. Owner and manager.
/// One party record, two doors: [kind] decides which list this screen is - customers or suppliers.
class PartiesScreen extends StatefulWidget {
  const PartiesScreen({super.key, required this.api, this.kind = 'CUSTOMER'});
  final Api api;
  final String kind;
  @override
  State<PartiesScreen> createState() => _PartiesScreenState();
}

class _PartiesScreenState extends State<PartiesScreen> {
  List<dynamic> parties = [];
  List<dynamic> purchases = [];
  Map<String, dynamic>? st;
  final search = TextEditingController();
  Map<int, int> balances = {}; // id -> remaining, from the balances screen's own numbers
  /// «الأعلى شراءً» orders customers by what they actually bought (the server does the sum).
  String sort = 'name';
  List<dynamic> loyaltyPhones = []; // numbers that accumulate without a customer record
  Map<String, dynamic>? loyalty; // the opened customer's loyalty summary
  bool get isSupplier => widget.kind == 'SUPPLIER';
  String get kindWord => isSupplier ? 'مورد' : 'عميل';
  String shopName = '';
  String? logo;

  @override
  void initState() {
    super.initState();
    _load();
    widget.api.get('/settings').then((s) { if (mounted && s is Map) setState(() => shopName = '${s['shopName']}'); }).catchError((_) {});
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
        if (mounted) setState(() => balances = real);
      }
    } on ApiError { /* no reports permission: no balances column */ }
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
    if (q.isEmpty) return parties;
    return parties.where((p) => '${p['name']}'.contains(q) || '${p['phone'] ?? ''}'.contains(q)).toList();
  }

  Future<void> _open(int id) async {
    final r = await guard(context, () => widget.api.get('/parties/$id'));
    if (mounted && r != null) setState(() => st = r as Map<String, dynamic>);
    loyalty = null;
    if (!isSupplier) _loadLoyalty(id);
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
    final name = TextEditingController(), phone = TextEditingController(), disc = TextEditingController();
    var supplier = isSupplier;
    final ok = await showDialog<bool>(context: context, builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(scrollable: true, 
      title: Text(isSupplier ? 'مورد جديد' : 'عميل جديد'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('partyName'), controller: name, decoration: const InputDecoration(labelText: 'الاسم')),
        TextField(key: const Key('partyPhone'), controller: phone, decoration: const InputDecoration(labelText: 'التليفون (اختياري)')),
        if (!supplier) TextField(key: const Key('partyDiscount'), controller: disc, keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'خصم ثابت % (اختياري)', helperText: 'بيتحسب لوحده في شاشة البيع لما رقمه يتكتب.')),
        if (!isSupplier) CheckboxListTile(key: const Key('partySupplier'), contentPadding: EdgeInsets.zero, value: supplier, onChanged: (v) => setD(() => supplier = v ?? false), title: const Text('ده مورّد (بنشتري منه)')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(key: const Key('partySave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ'))],
    )));
    if (ok != true || !mounted) return;
    final r = await guard(context, () => widget.api.post('/parties', {'name': name.text, 'phone': phone.text, 'kind': supplier ? 'SUPPLIER' : 'CUSTOMER', if (disc.text.trim().isNotEmpty) 'discountPct': int.tryParse(disc.text.trim()) ?? -1}));
    if (r != null) { await _load(); _open(r['id'] as int); }
  }

  /// Edit a customer's name, phone or standing discount (suppliers: name and phone).
  Future<void> _edit() async {
    final p = st!['party'];
    final supplier = p['kind'] == 'SUPPLIER';
    final name = TextEditingController(text: '${p['name']}'), phone = TextEditingController(text: '${p['phone'] ?? ''}'),
        disc = TextEditingController(text: (p['discountPct'] as int? ?? 0) > 0 ? '${p['discountPct']}' : '');
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(scrollable: true,
      title: Text('تعديل ${p['name']}'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('editPartyName'), controller: name, decoration: const InputDecoration(labelText: 'الاسم')),
        TextField(key: const Key('editPartyPhone'), controller: phone, decoration: InputDecoration(labelText: supplier ? 'التليفون (اختياري)' : 'التليفون (اختياري) - بيتحسب عليه الولاء والخصم')),
        if (!supplier) TextField(key: const Key('editPartyDiscount'), controller: disc, keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'خصم ثابت % (اختياري)', helperText: 'صفر أو فاضي = مفيش خصم. بيتحسب لوحده في شاشة البيع لما رقمه يتكتب.')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')), FilledButton(key: const Key('editPartySave'), onPressed: () => Navigator.pop(context, true), child: const Text('حفظ'))],
    ));
    if (ok != true || !mounted) return;
    final r = await guard(context, () => widget.api.patch('/parties/${p['id']}', {
      'name': name.text, 'phone': phone.text,
      if (!supplier) 'discountPct': disc.text.trim().isEmpty ? 0 : int.tryParse(disc.text.trim()) ?? -1,
    }));
    if (r != null) { toast(context, 'اتحفظ التعديل.'); await _load(); _open(p['id'] as int); }
  }

  Future<void> _entry(bool purchase) async {
    final supplier = st!['party']['kind'] == 'SUPPLIER';
    final amount = TextEditingController(), note = TextEditingController();
    var drawer = false;
    final ok = await showDialog<bool>(context: context, builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(scrollable: true, 
      title: Text(purchase ? 'بضاعة اتسلمت (آجل)' : supplier ? 'دفعنا للمورّد' : 'العميل دفع'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('entryAmount'), controller: amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'المبلغ')),
        TextField(controller: note, decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)')),
        if (!purchase) CheckboxListTile(key: const Key('entryDrawer'), contentPadding: EdgeInsets.zero, value: drawer, onChanged: (v) => setD(() => drawer = v ?? false), title: Text(supplier ? 'اتدفع من درج الكاش' : 'اتحط في درج الكاش')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(key: const Key('entrySave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ'))],
    )));
    if (ok != true || !mounted) return;
    final p = parseMoney(amount.text);
    if (p == null || p <= 0) { toast(context, 'المبلغ غير صحيح. اكتب أرقام فقط مثل 250 أو 250.50.', error: true); return; }
    final r = await guard(context, () => widget.api.post('/parties/${st!['party']['id']}/entry', {'kind': purchase ? 'PURCHASE' : 'PAYMENT', 'amountPiasters': p, 'note': note.text, 'fromDrawer': drawer}));
    if (r != null) { toast(context, 'اتسجل.'); _open(st!['party']['id']); }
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
    final s = st;
    final supplier = s != null && s['party']['kind'] == 'SUPPLIER';
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 280, child: Column(children: [
          Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(isSupplier ? 'الموردون' : 'العملاء', style: Theme.of(context).textTheme.titleLarge)),
          FilledButton.icon(key: const Key('addParty'), onPressed: _add, icon: const Icon(Icons.add), label: Text(isSupplier ? 'مورد جديد' : 'عميل جديد')),
          Padding(padding: const EdgeInsets.only(top: 4), child: Wrap(spacing: 4, runSpacing: 4, children: [
            TextButton.icon(key: const Key('exportPartiesCsv'), onPressed: shown.isEmpty ? null : () => _export('csv'), icon: const Icon(Icons.download, size: 18), label: const Text('CSV')),
            TextButton.icon(key: const Key('exportPartiesExcel'), onPressed: shown.isEmpty ? null : () => _export('xlsx'), icon: const Icon(Icons.table_view, size: 18), label: const Text('إكسل')),
            TextButton.icon(key: const Key('exportPartiesPdf'), onPressed: shown.isEmpty ? null : () => _export('pdf'), icon: const Icon(Icons.picture_as_pdf_outlined, size: 18), label: const Text('PDF')),
          ])),
          if (!isSupplier) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 6, runSpacing: 6, children: [
            ChoiceChip(key: const Key('sortName'), label: const Text('بالاسم'), selected: sort == 'name',
              onSelected: (_) { setState(() => sort = 'name'); _load(); }),
            ChoiceChip(key: const Key('sortValue'), label: const Text('الأعلى شراءً'), selected: sort == 'value',
              onSelected: (_) { setState(() => sort = 'value'); _load(); }),
          ])),
          const SizedBox(height: 10), // the search field's floating label needs its own room under the button
          TextField(key: const Key('partySearch'), controller: search, decoration: InputDecoration(labelText: 'دوّر بالاسم أو التليفون', prefixIcon: const Icon(Icons.search, size: 18)),
            onChanged: (_) => setState(() {})),
          Expanded(child: ListView(children: [
            for (final p in shown) ListTile(
              key: Key('party-${p['id']}'), dense: true, selected: s != null && s['party']['id'] == p['id'],
              title: Text(p['name']),
              subtitle: Text('${p['phone'] ?? ''}${isSupplier ? '' : '  -  اشترى ${fmtMoney(p['purchasesPiasters'] ?? 0)}'}${(p['discountPct'] as int? ?? 0) > 0 ? '  -  خصم ${p['discountPct']}%' : ''}'),
              trailing: Text(fmtMoney(balances[p['id']] ?? 0), key: Key('partyBalance-${p['id']}')),
              onTap: () => _open(p['id'] as int),
            ),
            if (shown.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text('مفيش $kindWord بالاسم ده.', textAlign: TextAlign.center)),
          ])),
        ])),
        const VerticalDivider(),
        Expanded(child: s == null ? const Center(child: Text('اختار حساب من القايمة أو اعمل حساب جديد. الحسابات اختيارية والبيع النقدي مش محتاجها.')) : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${s['party']['name']}', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text('${supplier ? 'اشتريناه' : 'اشترى'}: ${fmtMoney(s['boughtPiasters'])}'),
          Text('${supplier ? 'دفعنا' : 'دفع'}: ${fmtMoney(s['paidPiasters'])}'),
          Text('${supplier ? 'علينا' : 'عليه'} (المتبقي): ${fmtMoney(s['remainingPiasters'])}', key: const Key('remaining'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
          if (!supplier && (s['party']['discountPct'] as int? ?? 0) > 0) Text('خصم ثابت: ${s['party']['discountPct']}% (بيتحسب لوحده في شاشة البيع)', key: const Key('partyDiscountLine'), style: const TextStyle(fontWeight: FontWeight.bold)),
          if (!supplier) _loyaltyBlock(s),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            FilledButton(key: const Key('payEntry'), onPressed: () => _entry(false), child: Text(supplier ? 'دفعنا للمورّد' : 'العميل دفع')),
            if (supplier) OutlinedButton(key: const Key('purchaseEntry'), onPressed: () => _entry(true), child: const Text('بضاعة اتسلمت (آجل)')),
            OutlinedButton.icon(key: const Key('editParty'), onPressed: _edit, icon: const Icon(Icons.edit_outlined, size: 18), label: const Text('تعديل')),
          ]),
          const Divider(),
          Expanded(child: ListView(children: [
            for (final e in (s['entries'] as List)) ListTile(dense: true, title: Text('${e['kind'] == 'PURCHASE' ? 'بضاعة' : 'دفعة'}  ${fmtMoney(e['amountPiasters'])}'), subtitle: Text('${fmtWhen(e['at'])}${(e['note'] ?? '') != '' ? '  -  ${e['note']}' : ''}')),
            for (final x in (s['sales'] as List)) ListTile(dense: true, title: Text('فاتورة ${x['number']}  ${fmtMoney(x['totalPiasters'])}'), subtitle: Text('آجل ${fmtMoney(x['creditPiasters'])}')),
            if (isSupplier) ...[
              const Divider(),
              Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text('فواتير الشراء (${purchases.length})', style: const TextStyle(fontWeight: FontWeight.bold))),
              for (final p in purchases) ListTile(dense: true, key: Key('supPurchase-${p['number']}'),
                title: Text('فاتورة شراء ${fmtInvNo(p['number'])}  ${fmtMoney(p['totalPiasters'])}'),
                subtitle: Text('${p['status'] == 'VOID' ? 'ملغاة' : (p['status'] == 'RETURNED' ? 'مرتجعة' : 'نافذة')}  -  ${fmtWhen(p['at'])}')),
            ],
          ])),
        ])),
      ]),
    );
  }
}
