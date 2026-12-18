import 'package:flutter/material.dart';
import '../theme.dart';
import '../api.dart';
import '../money.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';
import 'ui.dart';
import 'table.dart';
import 'stocktakes.dart';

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
  final search = TextEditingController();
  String stockFilter = 'all'; // all | low | under
  /// Items that already have an open reorder alert (a hand receipt does not close one).
  Set<int> alertIds = {};

  @override
  void initState() { super.initState(); _load(); widget.api.dataVersion.addListener(_reload); }

  void _reload() { if (mounted) _load(); }

  @override
  void dispose() { widget.api.dataVersion.removeListener(_reload); search.dispose(); super.dispose(); }

  /// What the list shows: the search (name, barcode or item number) and one of the three filters.
  List<dynamic> get shown {
    final q = search.text.trim();
    return items.where((i) {
      final stock = ((i['stock'] as num?) ?? 0);
      if (stockFilter == 'low' && stock > 0) return false;
      if (stockFilter == 'under' && !low.any((l) => l['id'] == i['id'])) return false;
      if (q.isEmpty) return true;
      return '${i['name']}'.contains(q) || '${i['barcode'] ?? ''}'.contains(q) || '${i['id']}' == q;
    }).toList();
  }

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

  /// محاضر الجرد: قائمة المحاضر، وكل جرد بقى مستند مش تعديل صامت للرصيد.
  Future<void> _openStocktakes({int? number}) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => StocktakesScreen(api: widget.api, initialNumber: number)));
    if (mounted) _load();
  }

  /// «جرد» على صنف: بيفتح محضر مسودة فيه الصنف ده، والمخزون ما بيتغيرش غير بعد الترحيل.
  Future<void> _countItem(Map<String, dynamic> it) async {
    final d = await guard(context, () => widget.api.post('/stocktakes', {}));
    if (d is! Map) return;
    final number = (d['number'] as num).toInt();
    await guard(context, () => widget.api.post('/stocktakes/$number/lines', {'itemId': it['id'], 'countedQty': ((it['stock'] as num?) ?? 0).toInt()}));
    if (!mounted) return;
    await _openStocktakes(number: number);
  }

  Future<void> _act(Map<String, dynamic> it, String kind) async {
    if (kind == 'count') return _countItem(it);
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

  /// أزرار السطر صغيرة عشان التلاتة (استلام، جرد، إعدام) يفضلوا في سطر واحد جوه الصف.
  static final _actStyle = OutlinedButton.styleFrom(
    minimumSize: const Size(0, 32), padding: const EdgeInsets.symmetric(horizontal: 8),
    visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap);

  List<Widget> _stockCells(dynamic i, {required bool wide, required bool anyAction, required Set<dynamic> lowIds,
      required bool canReceive, required bool canCount, required bool canWriteOff}) {
    final weight = i['unitType'] == 'WEIGHT';
    final stock = ((i['stock'] as num?) ?? 0);
    final out = stock <= 0;
    final under = lowIds.contains(i['id']);
    final name = Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${i['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
      Text('${i['barcode'] ?? ''}${(i['shelf'] ?? '') != '' ? '  -  ${i['shelf']}' : ''}',
        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Brand.textSecondary)),
    ]);
    final qty = MoneyCell('${fmtQty(weight, stock.toInt())}${weight ? ' كجم' : ''}', tone: out ? Tone.bad : null, bold: true);
    final cells = <Widget>[name, qty];
    if (wide) cells.add(Center(child: StatusBadge(out ? 'خلص' : (under ? 'تحت الحد' : 'تمام'), out ? Tone.bad : (under ? Tone.warn : Tone.ok), dense: true)));
    if (wide && anyAction) {
      cells.add(Center(child: Wrap(spacing: 4, children: [
        if (canReceive) OutlinedButton(key: Key('receive-${i['id']}'), style: _actStyle, onPressed: () => _receive(i as Map<String, dynamic>), child: const Text('استلام')),
        if (canCount) OutlinedButton(key: Key('count-${i['id']}'), style: _actStyle, onPressed: () => _act(i as Map<String, dynamic>, 'count'), child: const Text('جرد')),
        if (canWriteOff) OutlinedButton(key: Key('writeoff-${i['id']}'), style: _actStyle, onPressed: () => _act(i as Map<String, dynamic>, 'write-off'), child: const Text('إعدام')),
      ])));
    }
    return cells;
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
        if (canCount) Align(alignment: AlignmentDirectional.centerStart, child: FilledButton.icon(key: const Key('stocktakeBtn'), onPressed: _openStocktakes, icon: const Icon(Icons.fact_check_outlined), label: const Text('محاضر الجرد'))),
        // سطر قصير بدل حيطة الأسماء: العدد بس، والتفاصيل في مركز التنبيهات
        if (low.isNotEmpty) Container(
          key: const Key('lowBanner'),
          width: double.infinity,
          margin: const EdgeInsets.only(top: 8, bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: Colors.orange.shade100, borderRadius: BorderRadius.circular(8)),
          child: Row(children: [
            const Icon(Icons.warning_amber_rounded, size: 18, color: Brand.textSecondary),
            const SizedBox(width: 8),
            Expanded(child: Text('نواقص: ${low.where((l) => ((l['stock'] as num?) ?? 0) <= 0).length}  -  تحت حد الطلب: ${low.where((l) => ((l['stock'] as num?) ?? 0) > 0).length}',
              key: const Key('lowBannerCounts'))),
            if (widget.onOpenAlerts != null && widget.api.can('purchase'))
              TextButton(key: const Key('openAlertsFromStock'), onPressed: widget.onOpenAlerts, child: const Text('افتح التنبيهات')),
          ]),
        ),
        const SizedBox(height: 8),
        TextField(key: const Key('stockSearch'), controller: search,
          decoration: const InputDecoration(labelText: 'دوّر بالاسم أو الباركود أو كود الصنف', prefixIcon: Icon(Icons.search, size: 18)),
          onChanged: (_) => setState(() {})),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          ChoiceChip(key: const Key('stockAll'), label: const Text('كل الأصناف'), selected: stockFilter == 'all',
            onSelected: (_) => setState(() => stockFilter = 'all')),
          ChoiceChip(key: const Key('stockLow'), label: const Text('اللي خلص'), selected: stockFilter == 'low',
            onSelected: (_) => setState(() => stockFilter = 'low')),
          ChoiceChip(key: const Key('stockUnder'), label: const Text('تحت حد الطلب'), selected: stockFilter == 'under',
            onSelected: (_) => setState(() => stockFilter = 'under')),
        ]),
        const SizedBox(height: 8),
        Expanded(child: LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= 620;
          final rows = shown;
          return Card(child: AlTable(
            cols: [
              const AlCol('الصنف', flex: 5),
              const AlCol('الرصيد', flex: 2, align: TextAlign.center),
              if (wide) const AlCol('الحالة', width: 84, align: TextAlign.center),
              if (wide && anyAction) const AlCol('إجراء', width: 250, align: TextAlign.center),
            ],
            rows: [for (final i in rows) _stockCells(i, wide: wide, anyAction: anyAction, lowIds: lowIds,
              canReceive: canReceive, canCount: canCount, canWriteOff: canWriteOff)],
            emptyText: 'مفيش أصناف بالبحث ده.',
          ));
        })),
      ]),
    );
  }
}
