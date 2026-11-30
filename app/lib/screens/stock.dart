import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import 'ui.dart';

class StockScreen extends StatefulWidget {
  const StockScreen({super.key, required this.api});
  final Api api;
  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> {
  List<dynamic> items = [], low = [];

  @override
  void initState() { super.initState(); _load(); widget.api.dataVersion.addListener(_reload); }

  void _reload() { if (mounted) _load(); }

  @override
  void dispose() { widget.api.dataVersion.removeListener(_reload); super.dispose(); }

  Future<void> _load() async {
    final a = await guard(context, () => widget.api.get('/items?limit=1000'));
    final b = await guard(context, () => widget.api.get('/stock/low'));
    if (mounted) setState(() { items = (a as List?) ?? []; low = (b as List?) ?? []; });
  }

  Future<void> _act(Map<String, dynamic> it, String kind) async {
    final title = {'receive': 'استلام بضاعة', 'count': 'جرد (الكمية الفعلية)', 'write-off': 'إعدام'}[kind]!;
    final n = await ask(context, '$title - ${it['name']}', label: (kind == 'count' ? 'الكمية المعدودة' : 'الكمية') + (it['unitType'] == 'WEIGHT' ? ' بالكيلو' : ''), number: it['unitType'] != 'WEIGHT');
    final isW = it['unitType'] == 'WEIGHT';
    int? v;
    if (isW) {
      final g = parseGrams(n ?? '');
      v = g ?? (kind == 'count' && (n ?? '').trim() == '0' ? 0 : null);
    } else {
      v = int.tryParse(n ?? '');
    }
    if (v == null) { if (n != null && mounted) toast(context, isW ? 'الوزن غير صحيح. اكتب رقم بالكيلو مثل 12.5.' : 'الكمية غير صحيحة. اكتب عدد صحيح.', error: true); return; }
    final body = <String, dynamic>{'itemId': it['id']};
    if (kind == 'count') body['counted'] = v; else body['qty'] = v;
    if (kind == 'write-off') {
      final reason = await ask(context, 'سبب الإعدام', label: 'تالف، منتهي...');
      if (reason == null) return;
      body['reason'] = reason;
    }
    final r = await guard(context, () => widget.api.post('/stock/$kind', body));
    if (r != null) _load();
  }

  @override
  Widget build(BuildContext context) {
    final owner = widget.api.role == 'OWNER';
    final lowIds = {for (final l in low) l['id']};
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(children: [
        if (low.isNotEmpty) Card(color: Colors.orange.shade100, child: Padding(padding: const EdgeInsets.all(8), child: Text('أصناف تحت حد الطلب: ${low.map((l) => l['name']).join('، ')}', key: const Key('lowBanner')))),
        Expanded(child: ListView(children: [
          for (final i in items)
            ListTile(
              title: Text(i['name']),
              subtitle: Text('الرصيد ${fmtQty(i['unitType'] == 'WEIGHT', i['stock'])}${i['unitType'] == 'WEIGHT' ? ' كجم' : ''}${lowIds.contains(i['id']) ? ' - ناقص' : ''}'),
              trailing: owner ? Wrap(spacing: 4, children: [
                OutlinedButton(onPressed: () => _act(i as Map<String, dynamic>, 'receive'), child: const Text('استلام')),
                OutlinedButton(onPressed: () => _act(i as Map<String, dynamic>, 'count'), child: const Text('جرد')),
                OutlinedButton(onPressed: () => _act(i as Map<String, dynamic>, 'write-off'), child: const Text('إعدام')),
              ]) : null,
            ),
        ])),
      ]),
    );
  }
}
