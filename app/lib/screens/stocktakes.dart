import 'package:flutter/material.dart';

import '../api.dart';
import '../money.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';
import 'table.dart';
import 'ui.dart';

/// محاضر الجرد: مستند مسودة بيتجمع فيه المعدود، و«ترحيل الجرد» هو اللي بيظبط الرصيد بالفرق بس.
class StocktakesScreen extends StatefulWidget {
  const StocktakesScreen({super.key, required this.api, this.initialNumber});
  final Api api;
  /// لو جاي من زرار «جرد» على صنف: بيفتح المحضر ده على طول.
  final int? initialNumber;
  @override
  State<StocktakesScreen> createState() => _StocktakesScreenState();
}

class _StocktakesScreenState extends State<StocktakesScreen> {
  List<dynamic> rows = [];
  Map<String, dynamic>? one;
  bool loading = true;

  @override
  void initState() { super.initState(); _load().then((_) { final n = widget.initialNumber; if (n != null) _open(n); }); }

  Future<void> _load() async {
    final r = await guard(context, () => widget.api.get('/stocktakes'));
    if (!mounted) return;
    setState(() { rows = (r as List?) ?? []; loading = false; });
  }

  Future<void> _open(int number) async {
    final r = await guard(context, () => widget.api.get('/stocktakes/$number'));
    if (r is Map && mounted) setState(() => one = Map<String, dynamic>.from(r));
  }

  Future<void> _create() async {
    final note = await ask(context, 'محضر جرد جديد', label: 'ملاحظة (اختياري)');
    if (note == null) return;
    final r = await guard(context, () => widget.api.post('/stocktakes', {'note': note}));
    if (r is Map && mounted) { await _load(); await _open((r['number'] as num).toInt()); }
  }

  Future<void> _setCounted(int itemId, int counted) async {
    final d = one!;
    final r = await guard(context, () => widget.api.post('/stocktakes/${d['number']}/lines', {'itemId': itemId, 'countedQty': counted}));
    if (r != null) await _open((d['number'] as num).toInt());
  }

  /// تعديل المعدود: حوار صغير بالرقم، وبيتحفظ في المسودة على طول (المخزون ما بيتغيرش).
  Future<void> _editCounted(Map<String, dynamic> l) async {
    final isW = l['unitType'] == 'WEIGHT';
    final v = await ask(context, 'المعدود - ${l['name']}', label: isW ? 'الوزن بالكيلو' : 'الكمية المعدودة',
      initial: isW ? (fmtQty(true, l['countedQty'])).replaceAll(',', '') : '${l['countedQty']}', number: true);
    if (v == null) return;
    final n = isW ? parseGrams(v) : int.tryParse(v.trim());
    if (n == null || n < 0) { if (mounted) toast(context, 'الكمية غير صحيحة. اكتب رقم صفر أو أكبر.', error: true); return; }
    await _setCounted(l['itemId'] as int, n);
  }

  Future<void> _addItem() async {
    final items = (await guard(context, () => widget.api.get('/items?limit=500'))) as List? ?? [];
    if (!mounted) return;
    final q = TextEditingController();
    final picked = await showDialog<Map<String, dynamic>?>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
      final term = q.text.trim();
      final list = items.where((i) => i is Map && (term.isEmpty || '${i['name']}'.contains(term) || '${i['barcode'] ?? ''}'.contains(term) || '${i['id']}' == term)).take(40).toList();
      return AlertDialog(title: const Text('ضيف صنف للمحضر'), content: SizedBox(width: 420, height: 420, child: Column(children: [
        TextField(key: const Key('stAddSearch'), controller: q, autofocus: true, decoration: const InputDecoration(labelText: 'اسم الصنف أو الباركود'), onChanged: (_) => setD(() {})),
        const SizedBox(height: 8),
        Expanded(child: ListView(children: [for (final i in list) ListTile(dense: true, key: Key('stPick-${i['id']}'),
          title: Text('${i['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('الرصيد: ${fmtQty(i['unitType'] == 'WEIGHT', i['stock'])}'),
          onTap: () => Navigator.pop(ctx, Map<String, dynamic>.from(i as Map)))]))
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء'))]);
    }));
    q.dispose();
    if (picked == null) return;
    await _setCounted(picked['id'] as int, ((picked['stock'] as num?) ?? 0).toInt());
  }

  Future<void> _post() async {
    final d = one!;
    Future<Map<String, dynamic>?> send({required bool confirm}) async {
      try {
        final r = await widget.api.post('/stocktakes/${d['number']}/post', {'confirm': confirm});
        return r is Map ? Map<String, dynamic>.from(r) : <String, dynamic>{};
      } on ApiError catch (e) {
        if (!mounted) return null;
        if (e.status == 409) {
          // الرصيد اتحرك: نعرض الدفتري والحالي والفرق ونطلب تأكيد الكمية النهائية
          final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
            title: const Text('الرصيد اتغير من وقت الجرد'),
            content: Text('${e.message}\n\nلو أكّدت، هيترحّل نفس الكمية المعدودة اللي في المحضر على الرصيد الحالي.'),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('رجوع أراجع')),
              FilledButton(key: const Key('stConfirmPost'), onPressed: () => Navigator.pop(ctx, true), child: const Text('أكّد وارحّل'))]));
          return ok == true ? send(confirm: true) : null;
        }
        toast(context, e.message, error: true);
        return null;
      }
    }
    final out = await send(confirm: false);
    if (out == null || !mounted) return;
    toast(context, 'اترحّل المحضر. الأصناف اللي اتحركت: ${out['posted'] ?? 0}');
    await _load();
    await _open((d['number'] as num).toInt());
  }

  Future<void> _print() async {
    final d = one!;
    final pp = await PrintPrefs.load();
    final shop = await widget.api.get('/settings');
    final lg = await widget.api.get('/settings/logo').catchError((_) => <String, dynamic>{});
    if (!mounted) return;
    await printSheet('stocktake-${d['number']}', () => buildStocktakePdf(
      shop: '${(shop as Map)['shopName']}', logo: decodeLogo('${(lg as Map)['data'] ?? ''}'),
      number: '${d['number']}', status: '${d['status']}', by: '${d['by']}', postedBy: '${d['postedBy'] ?? ''}',
      lines: [for (final l in (d['lines'] as List)) Map<String, dynamic>.from(l as Map)], paperKind: pp.paperKind));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(padding: const EdgeInsets.all(12), child: one == null ? _list() : _detail());
  }

  Widget _list() {
    return Column(children: [
      Row(children: [
        Text('محاضر الجرد', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(width: 8),
        Text('${rows.length}', style: TextStyle(fontSize: 12, color: mutedText(context))),
        const Spacer(),
        FilledButton.icon(key: const Key('stNew'), onPressed: _create, icon: const Icon(Icons.add, size: 18), label: const Text('محضر جديد')),
      ]),
      const SizedBox(height: 8),
      Expanded(child: Card(child: AlTable(
        cols: const [AlCol('رقم المحضر', flex: 2), AlCol('التاريخ', flex: 3), AlCol('الحالة', width: 90, align: TextAlign.center),
          AlCol('أصناف', flex: 2, align: TextAlign.center), AlCol('زيادة', flex: 2, align: TextAlign.center), AlCol('ناقص', flex: 2, align: TextAlign.center), AlCol('اللي عمله', flex: 3)],
        numbered: true,
        rows: [for (final d in rows) [
          Text('${d['number']}'),
          Text(fmtWhen(d['at'])),
          Center(child: StatusBadge(d['status'] == 'POSTED' ? 'مرحّل' : 'مسودة', d['status'] == 'POSTED' ? Tone.ok : Tone.warn, dense: true)),
          Text('${d['lines']}', textAlign: TextAlign.center),
          MoneyCell(_diffQty(d, plus: true), tone: Tone.ok),
          MoneyCell(_diffQty(d, plus: false), tone: Tone.bad),
          Text('${d['by']}', maxLines: 1, overflow: TextOverflow.ellipsis),
        ]],
        rowKeys: [for (final d in rows) Key('stRow-${d['number']}')],
        onTap: (i) => _open((rows[i]['number'] as num).toInt()),
        emptyText: 'مفيش محاضر جرد. اعمل محضر وابدأ عدّ.',
      ))),
    ]);
  }

  /// الفروق بالكمية: القطع لوحدها، والكيلو بالكيلو جنبها، وعدد الأصناف اللي فيها الفرق.
  /// (مينفعش نجمع قطعة وكيلو في رقم واحد.)
  String _qty(int pieces, int grams) {
    final bits = <String>[];
    if (pieces > 0) bits.add('$pieces');
    if (grams > 0) bits.add('${fmtQty(true, grams)} كجم');
    return bits.isEmpty ? '0' : bits.join(' + ');
  }

  String _diffText(String label, Map s, {required bool plus}) {
    final pieces = ((s[plus ? 'plusPieces' : 'minusPieces'] as num?) ?? 0).toInt();
    final grams = ((s[plus ? 'plusGrams' : 'minusGrams'] as num?) ?? 0).toInt();
    final lines = ((s[plus ? 'plusLines' : 'minusLines'] as num?) ?? 0).toInt();
    return '$label ${_qty(pieces, grams)}${lines > 0 ? ' (${_linesWord(lines)})' : ''}';
  }

  /// عدد الأصناف بالعربي: صنف واحد / صنفين / ٣ أصناف / ١١ صنف.
  String _linesWord(int n) => n == 1 ? 'صنف واحد' : n == 2 ? 'صنفين' : n <= 10 ? '$n أصناف' : '$n صنف';

  String _diffQty(Map d, {required bool plus}) => _qty(((d[plus ? 'plusPieces' : 'minusPieces'] as num?) ?? 0).toInt(),
      ((d[plus ? 'plusGrams' : 'minusGrams'] as num?) ?? 0).toInt());

  /// الفرق بإشارة مقروءة في العربية: الإشارة قبل الرقم على طول (LRM)، والكيلو بالكيلو.
  String _signed(bool weight, num v) {
    final n = v.toInt();
    if (n == 0) return '0';
    final body = fmtQty(weight, n.abs());
    return n > 0 ? '\u200E+$body' : '\u200E-$body';
  }

  /// قيمة الفرق بالجنيه بإشارة واضحة، والكلمة (عجز/زيادة) جنبها في الشاشة.
  String _signedMoney(int v) {
    if (v == 0) return fmtMoney(0);
    return v > 0 ? '\u200E+${fmtMoney(v)}' : '\u200E-${fmtMoney(-v)}';
  }

  Widget _detail() {
    final d = one!;
    final posted = d['status'] == 'POSTED';
    final s = (d['summary'] as Map?) ?? const {};
    final lines = (d['lines'] as List?) ?? const [];
    return Column(children: [
      Row(children: [
        IconButton(key: const Key('stBack'), onPressed: () => setState(() => one = null), icon: const Icon(Icons.arrow_forward)),
        Text('محضر جرد رقم ${d['number']}', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(width: 8),
        StatusBadge(posted ? 'مرحّل' : 'مسودة', posted ? Tone.ok : Tone.warn, dense: true),
        const SizedBox(width: 8),
        Flexible(child: Text('${d['by']}${posted ? '  -  رحّله ${d['postedBy']}' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: mutedText(context)))),
        const Spacer(),
        if (!posted) ...[
          OutlinedButton.icon(key: const Key('stAdd'), onPressed: _addItem, icon: const Icon(Icons.add, size: 18), label: const Text('ضيف صنف')),
          const SizedBox(width: 6),
          FilledButton.icon(key: const Key('stPost'), onPressed: lines.isEmpty ? null : _post, icon: const Icon(Icons.check, size: 18), label: const Text('ترحيل الجرد')),
        ] else
          OutlinedButton.icon(key: const Key('stPrint'), onPressed: _print, icon: const Icon(Icons.print_outlined, size: 18), label: const Text('طباعة')),
      ]),
      const SizedBox(height: 6),
      Container(height: 30, padding: const EdgeInsets.symmetric(horizontal: 10), decoration: BoxDecoration(color: headBg(context), borderRadius: BorderRadius.circular(8)),
        child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
          Text('أصناف ${s['lines'] ?? 0}', style: const TextStyle(fontSize: 12)),
          const SizedBox(width: 12), Text(_diffText('زيادة', s, plus: true), key: const Key('stPlusText'),
            style: TextStyle(fontSize: 12, color: toneColorOf(context, Tone.ok))),
          const SizedBox(width: 12), Text(_diffText('ناقص', s, plus: false), key: const Key('stMinusText'),
            style: TextStyle(fontSize: 12, color: toneColorOf(context, Tone.bad))),
          const SizedBox(width: 12),
          Text('صافي القيمة ${fmtMoney(((s['valuePiasters'] as num?)?.toInt() ?? 0).abs())}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          const SizedBox(width: 4),
          StatusBadge(((s['valuePiasters'] as num?)?.toInt() ?? 0) < 0 ? 'عجز' : ((s['valuePiasters'] as num?)?.toInt() ?? 0) > 0 ? 'زيادة' : 'مطابق',
            ((s['valuePiasters'] as num?)?.toInt() ?? 0) < 0 ? Tone.bad : ((s['valuePiasters'] as num?)?.toInt() ?? 0) > 0 ? Tone.ok : Tone.mute, dense: true),
        ]))),
      const SizedBox(height: 6),
      Expanded(child: Card(child: AlTable(
        cols: const [AlCol('الصنف', flex: 6), AlCol('الدفتري', flex: 2, align: TextAlign.center), AlCol('المعدود', flex: 2, align: TextAlign.center),
          AlCol('الفرق', flex: 2, align: TextAlign.center), AlCol('قيمة الفرق', flex: 3, align: TextAlign.center)],
        numbered: true,
        rows: [for (final l in lines) [
          Text('${l['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
          Text(fmtQty(l['unitType'] == 'WEIGHT', l['bookQty']), textAlign: TextAlign.center),
          posted
              ? Text(fmtQty(l['unitType'] == 'WEIGHT', l['countedQty']), textAlign: TextAlign.center)
              // المعدود بيتكتب بالضغط على الرقم: الجدول يفضل جدول، والتعديل حوار صغير
              : InkWell(key: Key('stCounted-${l['itemId']}'), onTap: () => _editCounted(l),
                  child: Container(padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                    decoration: BoxDecoration(border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(6)),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Text(fmtQty(l['unitType'] == 'WEIGHT', l['countedQty']), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                      const SizedBox(width: 4), const Icon(Icons.edit, size: 13),
                    ]))),
          MoneyCell(_signed(l['unitType'] == 'WEIGHT', l['diff'] as num), tone: (l['diff'] as num) < 0 ? Tone.bad : Tone.ok),
          MoneyCell(_signedMoney((l['valuePiasters'] as num?)?.toInt() ?? 0), tone: (l['diff'] as num) < 0 ? Tone.bad : Tone.ok),
        ]],
        rowKeys: [for (final l in lines) Key('stLine-${l['itemId']}')],
        emptyText: 'المحضر فاضي. ضيف الأصناف اللي هتعدّها.',
      ))),
    ]);
  }
}
