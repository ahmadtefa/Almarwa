import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';
import 'ui.dart';

class StockScreen extends StatefulWidget {
  const StockScreen({super.key, required this.api, this.onOpenAlerts});
  final Api api;
  /// يفتح مركز التنبيهات من غير ما يلف في القايمة. null لو الشاشة مش جوّه البرنامج الكامل.
  final VoidCallback? onOpenAlerts;
  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> {
  List<dynamic> items = [], low = [];
  /// Items that already have an open reorder alert (a hand receipt does not close one).
  Set<int> alertIds = {};

  @override
  void initState() { super.initState(); _load(); widget.api.dataVersion.addListener(_reload); }

  void _reload() { if (mounted) _load(); }

  @override
  void dispose() { widget.api.dataVersion.removeListener(_reload); super.dispose(); }

  Future<void> _load() async {
    final a = await guard(context, () => widget.api.get('/items?limit=1000'));
    final b = await guard(context, () => widget.api.get('/stock/low'));
    if (mounted) setState(() {
      items = (a as List?) ?? [];
      low = (b as List?) ?? [];
      alertIds = {for (final l in low) if (l['alertOpen'] == true) l['id'] as int};
    });
  }

  /// Stocktake: filter by shelf, scan or pick items, type the counted quantities, send once, see the differences.
  Future<void> _stocktake() async {
    if (items.isEmpty) await _load();
    final shelves = <String>{for (final i in items) if ('${i['shelf'] ?? ''}'.isNotEmpty) '${i['shelf']}'}.toList()..sort();
    String? shelf;
    final counted = <int, TextEditingController>{};
    final chosen = <int>{};
    final scan = TextEditingController();
    Map<String, dynamic>? result;
    await showDialog(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
      final visible = items.where((i) => shelf == null || '${i['shelf'] ?? ''}' == shelf).toList();
      return AlertDialog(scrollable: true,
        title: const Text('جرد المخزون'),
        content: SizedBox(width: 560, height: 480, child: Column(children: [
          if (result == null) ...[
            Row(children: [
              Expanded(child: TextField(key: const Key('takeScan'), controller: scan, autofocus: true,
                decoration: const InputDecoration(labelText: 'امسح الباركود أو اكتب كود الصنف', prefixIcon: Icon(Icons.qr_code_scanner)),
                onSubmitted: (v) {
                  final it = items.where((x) => '${x['barcode'] ?? ''}' == v.trim() || '${x['id']}' == v.trim()).firstOrNull;
                  if (it == null) { toast(ctx, 'الكود ده مش لصنف عندك. راجع الباركود أو اختار الصنف من القايمة.', error: true); return; }
                  setD(() { chosen.add(it['id'] as int); counted.putIfAbsent(it['id'] as int, () => TextEditingController()); scan.clear(); });
                })),
              const SizedBox(width: 8),
              DropdownButton<String?>(
                key: const Key('takeShelf'), value: shelf, hint: const Text('كل الأماكن'),
                items: [const DropdownMenuItem<String?>(value: null, child: Text('كل الأماكن')), for (final sh in shelves) DropdownMenuItem<String?>(value: sh, child: Text(sh))],
                onChanged: (v) => setD(() => shelf = v),
              ),
            ]),
            Row(children: [
              TextButton.icon(key: const Key('printCountSheet'),
                onPressed: () async {
                  final pp = await PrintPrefs.load();
                  final shop = await widget.api.get('/settings');
                  final lg = await widget.api.get('/settings/logo').catchError((_) => <String, dynamic>{});
                  await printSheet('count-sheet', () => buildShelfCountPdf(shop: '${(shop as Map)['shopName']}',
                    logo: decodeLogo('${(lg as Map)['data'] ?? ''}'), shelfLabel: shelf == null ? 'كل الرفوف' : shelf!,
                    items: [for (final i in visible) ShelfCountLine.of(i as Map<String, dynamic>)], paperKind: pp.paperKind));
                },
                icon: const Icon(Icons.print_outlined), label: const Text('اطبع ورقة الجرد (بلا أرقام النظام)')),
            ]),
            const Divider(),
            Expanded(child: ListView(children: [
              for (final i in visible.where((x) => chosen.contains(x['id'])))
                ListTile(dense: true, key: Key('take-${i['id']}'),
                  title: Text(i['name']),
                  subtitle: Text('الرصيد المسجل: ${fmtQty(i['unitType'] == 'WEIGHT', i['stock'])}${i['shelf'] != null ? '  -  ${i['shelf']}' : ''}'),
                  trailing: SizedBox(width: 120, child: TextField(key: Key('takeQty-${i['id']}'), controller: counted[i['id']], keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: i['unitType'] == 'WEIGHT' ? 'المعدود بالكيلو' : 'المعدود')))),
              if (chosen.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('امسح الأصناف اللي هتعدّها، أو اختارها من الزر ده ↓', textAlign: TextAlign.center)),
            ])),
            TextButton.icon(key: const Key('takePickAll'), onPressed: () => setD(() { for (final i in visible) { chosen.add(i['id'] as int); counted.putIfAbsent(i['id'] as int, () => TextEditingController()); } }),
              icon: const Icon(Icons.playlist_add), label: Text(shelf == null ? 'ضيف كل الأصناف' : 'ضيف أصناف «$shelf»')),
          ] else ...[
            Text('اتحفظ الجرد. المختلف: ${result!['summary']['changed']} من ${result!['summary']['counted']}  -  زيادة: ${result!['summary']['plus']}  -  ناقص: ${result!['summary']['minus']}${result!['summary']['valuePiasters'] != null ? '  -  قيمة الفرق: ${fmtMoney(result!['summary']['valuePiasters'] as int)}' : ''}',
              key: const Key('takeSummary'), style: const TextStyle(fontWeight: FontWeight.bold)),
            const Divider(),
            Expanded(child: ListView(children: [
              for (final r in (result!['rows'] as List).where((x) => x['diff'] != 0))
                ListTile(dense: true, title: Text(r['name']), trailing: Text('${r['before']} → ${r['after']} (${(r['diff'] as int) > 0 ? '+' : ''}${r['diff']})${r['valuePiasters'] != null ? '  -  ${fmtMoney(r['valuePiasters'] as int)}' : ''}',
                  style: TextStyle(color: (r['diff'] as int) < 0 ? Colors.red : Colors.green, fontWeight: FontWeight.bold))),
            ])),
          ],
        ])),
        actions: [
          if (result == null) ...[
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(key: const Key('takeSave'), onPressed: () async {
              final counts = <Map<String, dynamic>>[];
              for (final id in chosen) {
                final txt = counted[id]!.text.trim();
                if (txt.isEmpty) continue;
                final it = items.firstWhere((x) => x['id'] == id);
                final v = it['unitType'] == 'WEIGHT' ? parseGrams(txt) : int.tryParse(txt);
                if (v == null || v < 0) { toast(ctx, 'المعدود لـ«${it['name']}» غير صحيح. اكتب رقم صفر أو أكبر.', error: true); return; }
                counts.add({'itemId': id, 'counted': v});
              }
              if (counts.isEmpty) { toast(ctx, 'اكتب الكمية المعدودة لصنف واحد على الأقل.', error: true); return; }
              final r = await guard(ctx, () => widget.api.post('/stock/count-many', {'counts': counts}));
              if (r != null) { setD(() => result = r as Map<String, dynamic>); _load(); }
            }, child: const Text('حفظ الجرد')),
          ] else
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('تم')),
        ],
      );
    }));
  }

  /// Hand receipt: quantity, an optional cost (only for someone who may see cost), and a plain warning
  /// when the item already has an open reorder alert, because a hand receipt does not close one.
  Future<void> _receive(Map<String, dynamic> it) async {
    final isW = it['unitType'] == 'WEIGHT';
    final qty = TextEditingController();
    final cost = TextEditingController();
    final expiry = TextEditingController();
    final needsExpiry = it['hasExpiry'] == true;
    final withCost = widget.api.can('cost');
    final alertOpen = alertIds.contains(it['id']);
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: Text('استلام بضاعة - ${it['name']}'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(key: const Key('receiveQty'), controller: qty, autofocus: true, keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: isW ? 'الكمية بالكيلو' : 'الكمية', hintText: isW ? '12.5' : '10')),
        if (withCost) ...[
          const SizedBox(height: 8),
          TextField(key: const Key('receiveCost'), controller: cost, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'تكلفة الوحدة (اختياري)', hintText: 'اتركها فاضية وتحتفظ بالتكلفة الحالية')),
        ],
        if (needsExpiry) ...[
          const SizedBox(height: 8),
          TextField(key: const Key('receiveExpiry'), controller: expiry, keyboardType: TextInputType.datetime,
            decoration: const InputDecoration(labelText: 'تاريخ صلاحية التشغيلة (سنة-شهر-يوم)', hintText: '2027-01-15', helperText: 'الصنف ده متعلّم «له تاريخ صلاحية»: التاريخ مطلوب.')),
        ],
        if (alertOpen) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: Colors.orange.shade50, borderRadius: BorderRadius.circular(8)),
            child: const Text(
              'الصنف ده عليه تنبيه «حد الطلب» مفتوح. الاستلام اليدوي بيزوّد الكمية بس، ومش بيقفل التنبيه ولا بيربط البضاعة بفاتورة شراء. '
              'لو البضاعة جاية من مورد، سجّلها «فاتورة شراء». ولو ده تصحيح للرصيد، استخدم «جرد»، أو «إعدام» لو البضاعة تالفة.',
              style: TextStyle(fontSize: 12)),
          ),
        ],
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('receiveSave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('استلم')),
      ]));
    if (ok != true) return;
    final g = isW ? parseGrams(qty.text) : int.tryParse(qty.text.trim());
    if (g == null || g <= 0) {
      if (mounted) toast(context, isW ? 'الوزن غير صحيح. اكتب رقم بالكيلو مثل 12.5.' : 'الكمية غير صحيحة. اكتب عدد صحيح أكبر من صفر.', error: true);
      return;
    }
    final c = withCost && cost.text.trim().isNotEmpty ? parseMoney(cost.text) : null;
    if (withCost && cost.text.trim().isNotEmpty && c == null) {
      if (mounted) toast(context, 'التكلفة غير صحيحة. اكتب التكلفة بالأرقام مثل 7 أو 7.50، أو سيبها فاضية.', error: true);
      return;
    }
    if (needsExpiry && expiry.text.trim().isEmpty) {
      if (mounted) toast(context, '«${it['name']}» له تاريخ صلاحية. اكتب تاريخ صلاحية التشغيلة المستلمة.', error: true);
      return;
    }
    final body = <String, dynamic>{'itemId': it['id'], 'qty': g, if (c != null) 'costPiasters': c, if (needsExpiry) 'expiryDate': expiry.text.trim()};
    final r = await guard(context, () => widget.api.post('/stock/receive', body));
    if (r != null) _load();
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
    // each of the three stock actions has its own permission; a user without one never sees its button
    final canReceive = widget.api.can('stock_receive');
    final canCount = widget.api.can('stock_count');
    final canWriteOff = widget.api.can('stock_writeoff');
    final anyAction = canReceive || canCount || canWriteOff;
    final lowIds = {for (final l in low) l['id']};
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(children: [
        if (canCount) Align(alignment: AlignmentDirectional.centerStart, child: FilledButton.icon(key: const Key('stocktakeBtn'), onPressed: _stocktake, icon: const Icon(Icons.fact_check_outlined), label: const Text('جرد المخزون'))),
        // سطر قصير بدل حيطة الأسماء: العدد بس، والتفاصيل في مركز التنبيهات
        if (low.isNotEmpty) Container(
          key: const Key('lowBanner'),
          width: double.infinity,
          margin: const EdgeInsets.only(top: 8, bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: Colors.orange.shade100, borderRadius: BorderRadius.circular(8)),
          child: Row(children: [
            const Icon(Icons.warning_amber_rounded, size: 18, color: Colors.black54),
            const SizedBox(width: 8),
            Expanded(child: Text('نواقص: ${low.where((l) => ((l['stock'] as num?) ?? 0) <= 0).length}  -  تحت حد الطلب: ${low.where((l) => ((l['stock'] as num?) ?? 0) > 0).length}',
              key: const Key('lowBannerCounts'))),
            if (widget.onOpenAlerts != null && widget.api.can('purchase'))
              TextButton(key: const Key('openAlertsFromStock'), onPressed: widget.onOpenAlerts, child: const Text('افتح التنبيهات')),
          ]),
        ),
        Expanded(child: ListView(children: [
          for (final i in items)
            ListTile(
              title: Text(i['name']),
              subtitle: Text('الرصيد ${fmtQty(i['unitType'] == 'WEIGHT', i['stock'])}${i['unitType'] == 'WEIGHT' ? ' كجم' : ''}${lowIds.contains(i['id']) ? ' - ناقص' : ''}'),
              trailing: anyAction ? Wrap(spacing: 4, children: [
                if (canReceive) OutlinedButton(key: Key('receive-${i['id']}'), onPressed: () => _receive(i as Map<String, dynamic>), child: const Text('استلام')),
                if (canCount) OutlinedButton(key: Key('count-${i['id']}'), onPressed: () => _act(i as Map<String, dynamic>, 'count'), child: const Text('جرد')),
                if (canWriteOff) OutlinedButton(key: Key('writeoff-${i['id']}'), onPressed: () => _act(i as Map<String, dynamic>, 'write-off'), child: const Text('إعدام')),
              ]) : null,
            ),
        ])),
      ]),
    );
  }
}
