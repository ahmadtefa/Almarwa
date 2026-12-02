import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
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
  bool get isSupplier => widget.kind == 'SUPPLIER';
  String get kindWord => isSupplier ? 'مورد' : 'عميل';

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    final r = await guard(context, () => widget.api.get('/parties?kind=${widget.kind}'));
    if (mounted && r != null) setState(() => parties = r as List);
    try {
      final b = await widget.api.get('/parties/balances');
      if (b is Map && b['rows'] is List) {
        final real = <int, int>{ for (final x in (b['rows'] as List)) (x['id'] as int): (x['remainingPiasters'] as int) };
        if (mounted) setState(() => balances = real);
      }
    } on ApiError { /* no reports permission: no balances column */ }
    if (st != null) _open(st!['party']['id']);
  }

  List<dynamic> get shown {
    final q = search.text.trim();
    if (q.isEmpty) return parties;
    return parties.where((p) => '${p['name']}'.contains(q) || '${p['phone'] ?? ''}'.contains(q)).toList();
  }

  Future<void> _open(int id) async {
    final r = await guard(context, () => widget.api.get('/parties/$id'));
    if (mounted && r != null) setState(() => st = r as Map<String, dynamic>);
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
    final name = TextEditingController(), phone = TextEditingController();
    var supplier = isSupplier;
    final ok = await showDialog<bool>(context: context, builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(scrollable: true, 
      title: Text(isSupplier ? 'مورد جديد' : 'عميل جديد'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('partyName'), controller: name, decoration: const InputDecoration(labelText: 'الاسم')),
        TextField(controller: phone, decoration: const InputDecoration(labelText: 'التليفون (اختياري)')),
        if (!isSupplier) CheckboxListTile(key: const Key('partySupplier'), contentPadding: EdgeInsets.zero, value: supplier, onChanged: (v) => setD(() => supplier = v ?? false), title: const Text('ده مورّد (بنشتري منه)')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(key: const Key('partySave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ'))],
    )));
    if (ok != true || !mounted) return;
    final r = await guard(context, () => widget.api.post('/parties', {'name': name.text, 'phone': phone.text, 'kind': supplier ? 'SUPPLIER' : 'CUSTOMER'}));
    if (r != null) { await _load(); _open(r['id'] as int); }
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
          const SizedBox(height: 10), // the search field's floating label needs its own room under the button
          TextField(key: const Key('partySearch'), controller: search, decoration: InputDecoration(labelText: 'دوّر بالاسم أو التليفون', prefixIcon: const Icon(Icons.search, size: 18)),
            onChanged: (_) => setState(() {})),
          Expanded(child: ListView(children: [
            for (final p in shown) ListTile(
              key: Key('party-${p['id']}'), dense: true, selected: s != null && s['party']['id'] == p['id'],
              title: Text(p['name']), subtitle: Text('${p['phone'] ?? ''}'),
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
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            FilledButton(key: const Key('payEntry'), onPressed: () => _entry(false), child: Text(supplier ? 'دفعنا للمورّد' : 'العميل دفع')),
            if (supplier) OutlinedButton(key: const Key('purchaseEntry'), onPressed: () => _entry(true), child: const Text('بضاعة اتسلمت (آجل)')),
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
