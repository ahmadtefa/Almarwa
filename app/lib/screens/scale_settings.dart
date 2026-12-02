import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import 'ui.dart';

/// «باركود الميزان»: how the shop's scale prints its label, and a field to try a label before using it at the till.
class ScaleSettings extends StatefulWidget {
  const ScaleSettings({super.key, required this.api});
  final Api api;
  @override
  State<ScaleSettings> createState() => _ScaleSettingsState();
}

class _ScaleSettingsState extends State<ScaleSettings> {
  final prefix = TextEditingController(), codeLen = TextEditingController(), weightLen = TextEditingController(), decimals = TextEditingController(), probe = TextEditingController();
  String? result;
  bool resultOk = false;

  @override
  void initState() {
    super.initState();
    widget.api.get('/settings').then((s) {
      if (!mounted || s is! Map<String, dynamic>) return;
      prefix.text = '${s['scalePrefix'] ?? '2'}'; codeLen.text = '${s['scaleCodeLen'] ?? '6'}';
      weightLen.text = '${s['scaleWeightLen'] ?? '5'}'; decimals.text = '${s['scaleDecimals'] ?? '3'}';
      setState(() {});
    }).catchError((_) {});
  }

  Future<void> _save() async {
    final r = await guard(context, () => widget.api.put('/settings', {'scalePrefix': prefix.text.trim(), 'scaleCodeLen': codeLen.text.trim(), 'scaleWeightLen': weightLen.text.trim(), 'scaleDecimals': decimals.text.trim()}));
    if (r != null && mounted) toast(context, 'اتحفظ باركود الميزان.');
  }

  Future<void> _try() async {
    final code = probe.text.trim();
    if (code.isEmpty) { setState(() { result = 'اكتب أرقام الملصق الأول (13 رقم).'; resultOk = false; }); return; }
    final r = await guard(context, () => widget.api.get('/items/scale/test?code=${Uri.encodeComponent(code)}'));
    if (r is! Map || !mounted) return;
    setState(() {
      if (r['ok'] != true) { result = '${r['why']}'; resultOk = false; return; }
      final kg = fmtQty(true, r['weightGrams'] as int);
      final item = r['item'];
      resultOk = item != null;
      result = item == null
          ? 'الكود ${r['scaleCode']} والوزن $kg كجم، بس مفيش صنف موزون بالكود ده. اكتبه في خانة «كود الميزان» في الصنف.'
          : 'الصنف: ${item['name']} - الوزن: $kg كجم';
    });
  }

  Widget _num(String label, TextEditingController c, Key k) => SizedBox(width: 120, child: TextField(key: k, controller: c, keyboardType: TextInputType.number, textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: label)));

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Text('لو عندك ميزان بيطبع ملصق باركود للصنف الموزون: البداية + كود الصنف + الوزن + رقم تحقق = 13 رقم. '
        'اكتب كود الميزان في كل صنف موزون من شاشة الأصناف. الباركود العادي للصنف دايمًا له الأولوية.', style: TextStyle(fontSize: 12)),
    const SizedBox(height: 8),
    Wrap(spacing: 8, runSpacing: 8, children: [
      _num('البداية', prefix, const Key('scalePrefix')), _num('أرقام الكود', codeLen, const Key('scaleCodeLen')),
      _num('أرقام الوزن', weightLen, const Key('scaleWeightLen')), _num('العشري (3 = جرام)', decimals, const Key('scaleDecimals')),
    ]),
    const SizedBox(height: 6),
    Align(alignment: AlignmentDirectional.centerStart, child: OutlinedButton(key: const Key('scaleSave'), onPressed: _save, child: const Text('حفظ'))),
    const SizedBox(height: 10),
    TextField(key: const Key('scaleProbe'), controller: probe, keyboardType: TextInputType.number, textDirection: TextDirection.ltr, onSubmitted: (_) => _try(),
      decoration: const InputDecoration(labelText: 'جرّب باركود', hintText: 'اكتب أرقام ملصق الميزان')),
    const SizedBox(height: 6),
    Align(alignment: AlignmentDirectional.centerStart, child: OutlinedButton(key: const Key('scaleTry'), onPressed: _try, child: const Text('جرّب'))),
    if (result != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(result!, key: const Key('scaleResult'), style: TextStyle(fontWeight: FontWeight.bold, color: resultOk ? Colors.green.shade800 : Colors.red.shade800))),
  ]);
}
