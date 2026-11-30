import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import 'ui.dart';

/// Optional customer / supplier accounts: statement (bought, paid, remaining) and one small payment form. Owner and manager.
class PartiesScreen extends StatefulWidget {
  const PartiesScreen({super.key, required this.api});
  final Api api;
  @override
  State<PartiesScreen> createState() => _PartiesScreenState();
}

class _PartiesScreenState extends State<PartiesScreen> {
  List<dynamic> parties = [];
  Map<String, dynamic>? st;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    final r = await guard(context, () => widget.api.get('/parties'));
    if (mounted && r != null) setState(() => parties = r as List);
    if (st != null) _open(st!['party']['id']);
  }

  Future<void> _open(int id) async {
    final r = await guard(context, () => widget.api.get('/parties/$id'));
    if (mounted && r != null) setState(() => st = r as Map<String, dynamic>);
  }

  Future<void> _add() async {
    final name = TextEditingController(), phone = TextEditingController();
    var supplier = false;
    final ok = await showDialog<bool>(context: context, builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(scrollable: true, 
      title: const Text('حساب جديد'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('partyName'), controller: name, decoration: const InputDecoration(labelText: 'الاسم')),
        TextField(controller: phone, decoration: const InputDecoration(labelText: 'التليفون (اختياري)')),
        CheckboxListTile(key: const Key('partySupplier'), contentPadding: EdgeInsets.zero, value: supplier, onChanged: (v) => setD(() => supplier = v ?? false), title: const Text('ده مورّد (بنشتري منه)')),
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
        SizedBox(width: 260, child: Column(children: [
          FilledButton.icon(key: const Key('addParty'), onPressed: _add, icon: const Icon(Icons.add), label: const Text('حساب جديد')),
          Expanded(child: ListView(children: [
            for (final p in parties) ListTile(
              key: Key('party-${p['id']}'), dense: true, selected: s != null && s['party']['id'] == p['id'],
              title: Text(p['name']), subtitle: Text(p['kind'] == 'SUPPLIER' ? 'مورّد' : 'عميل'),
              onTap: () => _open(p['id'] as int),
            ),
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
            for (final e in (s['entries'] as List)) ListTile(dense: true, title: Text('${e['kind'] == 'PURCHASE' ? 'بضاعة' : 'دفعة'}  ${fmtMoney(e['amountPiasters'])}'), subtitle: Text('${DateTime.parse(e['at']).toLocal().toString().substring(0, 16)}${(e['note'] ?? '') != '' ? '  -  ${e['note']}' : ''}')),
            for (final x in (s['sales'] as List)) ListTile(dense: true, title: Text('فاتورة ${x['number']}  ${fmtMoney(x['totalPiasters'])}'), subtitle: Text('آجل ${fmtMoney(x['creditPiasters'])}')),
          ])),
        ])),
      ]),
    );
  }
}
