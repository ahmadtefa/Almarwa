import 'package:flutter/material.dart';

import 'api.dart';
import 'kayan.dart';

/// The office's warehouses, and a transfer between any two of them.
///
/// Every warehouse is listed for looking; the shop store is the one this till
/// sells from (1068 v5, 4.3). A transfer asked here goes to the office, which
/// decides the stages: arriving at the shop store waits for a receipt approved
/// there, and every other pair moves at once (4.1, 4.2, 4.4).
Future<void> showKayanWarehouses(BuildContext context, Api api) => showDialog<void>(
      context: context,
      builder: (_) => _KayanWarehouses(api: api),
    );

class _KayanWarehouses extends StatefulWidget {
  const _KayanWarehouses({required this.api});
  final Api api;
  @override
  State<_KayanWarehouses> createState() => _KayanWarehousesState();
}

class _Line {
  _Line(this.kayanId, this.name, this.quantity);
  final String kayanId, name;
  String quantity;
}

class _KayanWarehousesState extends State<_KayanWarehouses> {
  List<KayanWarehouse> warehouses = const [];
  List<KayanItem> items = const [];
  final List<_Line> lines = [];
  String? from, to;
  final note = TextEditingController();
  bool loading = true, busy = false;
  String error = '', result = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { loading = true; error = ''; });
    try {
      final list = await fetchKayanWarehouses(widget.api);
      final catalogue = await fetchKayanItems(widget.api);
      if (!mounted) return;
      setState(() {
        warehouses = list;
        items = catalogue;
        from ??= list.where((w) => w.isShop).map((w) => w.id).firstOrNull ?? (list.isEmpty ? null : list.first.id);
        to ??= list.where((w) => !w.isShop).map((w) => w.id).firstOrNull ?? (list.length > 1 ? list[1].id : null);
        loading = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() { loading = false; error = e is ApiError ? e.message : 'مش قادر أقرا مخازن المروه دلوقتي.'; });
    }
  }

  Future<void> _addLine() async {
    if (items.isEmpty) return;
    String? picked = items.first.kayanId;
    final qty = TextEditingController(text: '1');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
        title: const Text('صنف في التحويل'),
        content: SizedBox(width: 380, child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            key: const Key('transferItem'),
            initialValue: picked,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'الصنف'),
            items: [for (final i in items) DropdownMenuItem(value: i.kayanId, child: Text('${i.name}  ·  ${(i.pricePiasters / 100).toStringAsFixed(2)} ج.م', overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setD(() => picked = v),
          ),
          const SizedBox(height: 8),
          TextField(key: const Key('transferQty'), controller: qty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'الكمية')),
        ])),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('transferAddLine'), onPressed: () => Navigator.pop(ctx, true), child: const Text('أضف'))],
      )),
    );
    if (ok != true) return;
    final item = items.firstWhere((i) => i.kayanId == picked, orElse: () => items.first);
    final value = qty.text.trim();
    if (double.tryParse(value) == null || (double.tryParse(value) ?? 0) <= 0) {
      setState(() => error = 'الكمية لازم تكون رقم أكبر من صفر.');
      return;
    }
    setState(() { lines.add(_Line(item.kayanId, item.name, value)); error = ''; });
  }

  Future<void> _send() async {
    if (from == null || to == null) { setState(() => error = 'اختار مخزن الصرف ومخزن الاستلام.'); return; }
    if (from == to) { setState(() => error = 'مخزن الصرف ومخزن الاستلام نفس المخزن.'); return; }
    if (lines.isEmpty) { setState(() => error = 'ضيف صنف واحد على الأقل.'); return; }
    setState(() { busy = true; error = ''; result = ''; });
    try {
      final r = await postKayanTransfer(widget.api,
          fromWarehouseId: from!, toWarehouseId: to!, note: note.text,
          lines: [for (final l in lines) {'kayanId': l.kayanId, 'quantity': l.quantity}]);
      if (!mounted) return;
      final waiting = r['waitsForReceipt'] == true;
      setState(() {
        busy = false;
        result = waiting
            ? 'التحويل ${r['documentNumber'] ?? ''} وصل للمروه، ومستني اعتماد الاستلام هناك.'
            : 'التحويل ${r['documentNumber'] ?? ''} اتسجل في المروه.';
        lines.clear();
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() { busy = false; error = e is ApiError ? e.message : 'التحويل ما اتسجلش.'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context);
    return AlertDialog(
      title: Row(children: [
        const Icon(Icons.warehouse_outlined),
        const SizedBox(width: 8),
        const Expanded(child: Text('مخازن المروه')),
        IconButton(tooltip: 'تحديث', onPressed: loading ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      content: SizedBox(
        width: 560,
        height: 460,
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final w in warehouses)
                  ListTile(dense: true, leading: Icon(w.isShop ? Icons.storefront : Icons.warehouse_outlined, size: 18),
                    title: Text(w.name), trailing: w.isShop ? const Text('مخزن المحل · البيع من هنا', style: TextStyle(fontSize: 11)) : null),
                const Divider(),
                Text('تحويل بين مخزنين', style: th.textTheme.titleSmall),
                const SizedBox(height: 6),
                Row(children: [
                  Expanded(child: DropdownButtonFormField<String>(
                    key: const Key('transferFrom'), initialValue: from, isExpanded: true,
                    decoration: const InputDecoration(labelText: 'من مخزن'),
                    items: [for (final w in warehouses) DropdownMenuItem(value: w.id, child: Text(w.name, overflow: TextOverflow.ellipsis))],
                    onChanged: (v) => setState(() => from = v))),
                  const SizedBox(width: 8),
                  Expanded(child: DropdownButtonFormField<String>(
                    key: const Key('transferTo'), initialValue: to, isExpanded: true,
                    decoration: const InputDecoration(labelText: 'إلى مخزن'),
                    items: [for (final w in warehouses) DropdownMenuItem(value: w.id, child: Text(w.name, overflow: TextOverflow.ellipsis))],
                    onChanged: (v) => setState(() => to = v))),
                ]),
                const SizedBox(height: 8),
                for (final l in lines)
                  Row(children: [
                    Expanded(child: Text('${l.name} × ${l.quantity}')),
                    IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => setState(() => lines.remove(l))),
                  ]),
                Align(alignment: AlignmentDirectional.centerStart, child: TextButton.icon(key: const Key('transferAdd'), onPressed: _addLine, icon: const Icon(Icons.add), label: const Text('ضيف صنف'))),
                TextField(controller: note, decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)')),
                if (error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(error, key: const Key('transferError'), style: TextStyle(color: th.colorScheme.error))),
                if (result.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(result, key: const Key('transferResult'), style: const TextStyle(color: Colors.green))),
              ])),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إغلاق')),
        FilledButton.icon(key: const Key('transferSend'), onPressed: busy ? null : _send, icon: const Icon(Icons.swap_horiz), label: Text(busy ? 'بيتحوّل…' : 'حوّل')),
      ],
    );
  }
}
