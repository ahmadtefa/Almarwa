import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import 'ui.dart';

class ItemsScreen extends StatefulWidget {
  const ItemsScreen({super.key, required this.api});
  final Api api;
  @override
  State<ItemsScreen> createState() => _ItemsScreenState();
}

class _ItemsScreenState extends State<ItemsScreen> {
  List<dynamic> items = [];
  final q = TextEditingController();

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    final r = await guard(context, () => widget.api.get('/items?q=${Uri.encodeComponent(q.text.trim())}'));
    if (r != null && mounted) setState(() => items = r as List);
  }

  Future<void> _edit([Map<String, dynamic>? it]) async {
    final name = TextEditingController(text: it?['name']), bc = TextEditingController(text: it?['barcode'] ?? ''),
        price = TextEditingController(text: it == null ? '' : fmtMoney(it['pricePiasters']).replaceAll(',', '')),
        cost = TextEditingController(text: it == null ? '' : fmtMoney(it['costPiasters']).replaceAll(',', '')),
        min = TextEditingController(text: '${it?['minStock'] ?? 0}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(it == null ? 'صنف جديد' : 'تعديل صنف'),
        content: SizedBox(width: 340, child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'الاسم')),
          TextField(controller: bc, decoration: const InputDecoration(labelText: 'الباركود (اختياري)')),
          TextField(controller: price, decoration: const InputDecoration(labelText: 'سعر البيع')),
          TextField(controller: cost, decoration: const InputDecoration(labelText: 'سعر التكلفة')),
          TextField(controller: min, decoration: const InputDecoration(labelText: 'حد الطلب (تنبيه نقص)')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حفظ')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final p = parseMoney(price.text), c = parseMoney(cost.text.isEmpty ? '0' : cost.text);
    if (p == null || c == null) { toast(context, 'السعر غير صحيح. اكتب أرقام فقط مثل 25 أو 25.50.', error: true); return; }
    final body = {'name': name.text, 'barcode': bc.text.trim(), 'pricePiasters': p, 'costPiasters': c, 'minStock': int.tryParse(min.text) ?? 0};
    final r = await guard(context, () => it == null ? widget.api.post('/items', body) : widget.api.put('/items/${it['id']}', body));
    if (r != null) _load();
  }

  @override
  Widget build(BuildContext context) {
    final owner = widget.api.role == 'OWNER';
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(children: [
        Row(children: [
          Expanded(child: TextField(controller: q, decoration: const InputDecoration(labelText: 'بحث بالاسم أو الباركود'), onSubmitted: (_) => _load())),
          const SizedBox(width: 8),
          if (owner) FilledButton.icon(key: const Key('addItem'), onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('صنف جديد')),
        ]),
        Expanded(child: ListView(children: [
          for (final i in items)
            ListTile(
              title: Text(i['name']),
              subtitle: Text('${i['barcode'] ?? 'بدون باركود'} - رصيد ${i['stock']}'),
              trailing: Text(fmtMoney(i['pricePiasters'])),
              onTap: owner ? () => _edit(i as Map<String, dynamic>) : null,
            ),
        ])),
      ]),
    );
  }
}
