import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import 'ui.dart';

/// «تغيير الأسعار»: one change for every item on the list (نسبة، مبلغ، أو هامش)، مع معاينة القديم والجديد قبل ما يتحفظ أي حاجة.
/// Returns true when prices were changed.
Future<bool> showBulkPrice(BuildContext context, Api api, List<int> ids) async {
  final res = await showDialog<bool>(context: context, builder: (_) => _BulkPriceDialog(api: api, ids: ids));
  return res == true;
}

class _BulkPriceDialog extends StatefulWidget {
  const _BulkPriceDialog({required this.api, required this.ids});
  final Api api;
  final List<int> ids;
  @override
  State<_BulkPriceDialog> createState() => _BulkPriceDialogState();
}

class _BulkPriceDialogState extends State<_BulkPriceDialog> {
  String mode = 'PCT';
  int roundTo = 50;
  final value = TextEditingController();
  Map<String, dynamic>? preview;

  Map<String, dynamic>? _body({required bool previewOnly}) {
    final t = value.text.trim();
    num? v;
    if (mode == 'ADD') { final m = parseMoneySigned(t); v = m; } else { v = num.tryParse(t.replaceAll(',', '.')); }
    if (v == null) { toast(context, mode == 'ADD' ? 'اكتب المبلغ بالأرقام (سالب = تخفيض).' : 'اكتب النسبة بالأرقام (سالب = تخفيض).', error: true); return null; }
    return {'ids': widget.ids, 'mode': mode, 'value': v, 'roundTo': roundTo, 'preview': previewOnly};
  }

  Future<void> _preview() async {
    final b = _body(previewOnly: true);
    if (b == null) return;
    final r = await guard(context, () => widget.api.post('/items/bulk-price', b));
    if (r is Map<String, dynamic> && mounted) setState(() => preview = r);
  }

  Future<void> _apply() async {
    final b = _body(previewOnly: false);
    if (b == null) return;
    final r = await guard(context, () => widget.api.post('/items/bulk-price', b));
    if (r is Map<String, dynamic> && mounted) {
      toast(context, 'اتغيّر سعر ${r['count']} صنف.');
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canMargin = widget.api.can('cost');
    final p = preview;
    return AlertDialog(
      scrollable: true,
      title: Text('تغيير سعر ${widget.ids.length} صنف'),
      content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButtonFormField<String>(isExpanded: true, key: const Key('bulkMode'), value: mode, decoration: const InputDecoration(labelText: 'طريقة التغيير'), items: [
          const DropdownMenuItem(value: 'PCT', child: Text('نسبة % (زيادة أو تخفيض)')),
          const DropdownMenuItem(value: 'ADD', child: Text('مبلغ ثابت (زيادة أو تخفيض)')),
          if (canMargin) const DropdownMenuItem(value: 'MARGIN', child: Text('حسب هامش ربح %')),
        ], onChanged: (v) => setState(() { mode = v!; preview = null; })),
        TextField(key: const Key('bulkValue'), controller: value, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            decoration: InputDecoration(labelText: mode == 'ADD' ? 'المبلغ (مثلاً 2 أو -1)' : mode == 'MARGIN' ? 'الهامش % (مثلاً 20)' : 'النسبة % (مثلاً 10 أو -5)'), onChanged: (_) => setState(() => preview = null)),
        DropdownButtonFormField<int>(isExpanded: true, key: const Key('bulkRound'), value: roundTo, decoration: const InputDecoration(labelText: 'تقريب السعر'), items: const [
          DropdownMenuItem(value: 1, child: Text('من غير تقريب')),
          DropdownMenuItem(value: 25, child: Text('لأقرب ربع جنيه')),
          DropdownMenuItem(value: 50, child: Text('لأقرب نص جنيه')),
          DropdownMenuItem(value: 100, child: Text('لأقرب جنيه')),
        ], onChanged: (v) => setState(() { roundTo = v!; preview = null; })),
        if (p != null) ...[
          const Divider(),
          Text('هيتغيّر ${p['count']} صنف${(p['unitsNotChanged'] ?? 0) > 0 ? '، و${p['unitsNotChanged']} منهم عليهم وحدات بيع تانية (كرتونة...) وأسعارها ما بتتغيرش' : ''}.', key: const Key('bulkCount')),
          SizedBox(height: 220, child: ListView(children: [
            for (final r in (p['rows'] as List).where((r) => r['changed'] == true))
              ListTile(dense: true, title: Text('${r['name']}'), subtitle: Text('${fmtMoney(r['oldPiasters'])}  ←  ${fmtMoney(r['newPiasters'])}${r['marginPct'] != null ? '  (هامش ${r['marginPct']}%)' : ''}')),
          ])),
        ],
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
        if (p == null) FilledButton(key: const Key('bulkPreview'), onPressed: _preview, child: const Text('معاينة'))
        else FilledButton(key: const Key('bulkApply'), onPressed: (p['count'] as int) == 0 ? null : _apply, child: const Text('تأكيد التغيير')),
      ],
    );
  }
}

/// Like parseMoney but a leading minus is allowed (a price cut). Piasters, or null for a bad entry.
int? parseMoneySigned(String s) {
  final t = s.trim();
  if (t.startsWith('-')) { final v = parseMoney(t.substring(1)); return v == null ? null : -v; }
  return parseMoney(t);
}

/// «تنبيه هامش الربح»: أقل هامش يرضى بيه صاحب المحل. لو فاتورة شراء خلّت هامش صنف أقل منه، بيظهر سؤال تعديل السعر (0 = من غير تنبيه).
class MarginSettings extends StatefulWidget {
  const MarginSettings({super.key, required this.api});
  final Api api;
  @override
  State<MarginSettings> createState() => _MarginSettingsState();
}

class _MarginSettingsState extends State<MarginSettings> {
  final pct = TextEditingController(text: '10');
  @override
  void initState() {
    super.initState();
    widget.api.get('/settings').then((s) { if (mounted && s is Map) setState(() => pct.text = '${s['minMarginPct'] ?? 10}'); }).catchError((_) {});
  }

  Future<void> _save() async {
    final r = await guard(context, () => widget.api.put('/settings', {'minMarginPct': pct.text.trim()}));
    if (r != null && mounted) toast(context, 'اتحفظ أقل هامش.');
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('لما فاتورة شراء ترفع تكلفة صنف لدرجة إن هامش سعر بيعه يبقى أقل من الرقم ده، البرنامج يسألك تعدّل السعر. اكتب 0 لو مش عايز تنبيه. بيظهر للي يشوف التكلفة بس.', style: TextStyle(fontSize: 13)),
        TextField(key: const Key('minMarginPct'), controller: pct, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'أقل هامش ربح %')),
        Align(alignment: AlignmentDirectional.centerEnd, child: Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton(key: const Key('saveMargin'), onPressed: _save, child: const Text('حفظ')))),
      ]);
}
