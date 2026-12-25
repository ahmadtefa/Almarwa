import 'dart:ui' show FontFeature;
import 'package:flutter/material.dart';
import '../api.dart';
import '../party_pick.dart';
import '../money.dart';
import 'ui.dart';
import 'table.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';

/// Purchase invoices: new invoice (many items, supplier account), search old ones, return, void.
class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key, required this.api});
  final Api api;
  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  List<dynamic> list = [], suppliers = [], items = [];
  final qNumber = TextEditingController(), qFrom = TextEditingController(), qTo = TextEditingController();
  int? qSupplier, qItem;
  bool busy = false;

  @override
  void initState() { super.initState(); _load(); _meta(); widget.api.dataVersion.addListener(_reload); }
  void _reload() { if (mounted) _load(); }
  @override
  void dispose() { widget.api.dataVersion.removeListener(_reload); super.dispose(); }

  Future<void> _meta() async {
    final s = await guard(context, () => widget.api.get('/parties?kind=SUPPLIER'));
    final i = await guard(context, () => widget.api.get('/items?limit=1000'));
    if (mounted) setState(() { suppliers = (s as List?) ?? []; items = (i as List?) ?? []; });
  }

  Future<void> _load() async {
    setState(() => busy = true);
    final q = <String>[];
    if (qNumber.text.trim().isNotEmpty) q.add('number=${Uri.encodeComponent(qNumber.text.trim())}');
    if (qSupplier != null) q.add('supplierId=$qSupplier');
    if (qItem != null) q.add('itemId=$qItem');
    if (qFrom.text.trim().isNotEmpty) q.add('from=${qFrom.text.trim()}');
    if (qTo.text.trim().isNotEmpty) q.add('to=${qTo.text.trim()}');
    final r = await guard(context, () => widget.api.get('/purchases${q.isEmpty ? '' : '?${q.join('&')}'}'));
    if (mounted) setState(() { list = (r as List?) ?? []; busy = false; });
  }

  Future<String?> _date(String title) async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: now, firstDate: DateTime(2020), lastDate: now.add(const Duration(days: 1)));
    if (d == null) return null;
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  String _status(String s) => switch (s) { 'VOID' => 'ملغاة', 'RETURNED' => 'مرتجعة كلها', 'PARTIALLY_RETURNED' => 'مرتجعة جزء', _ => '' };

  String _purchaseSubtitle(dynamic p) {
    final st = _status('${p['status']}');
    return '${p['at'].toString().substring(0, 10)}${p['supplier'] != null ? "  -  ${p['supplier']['name']}" : ''}  -  ${p['itemNames']}${st.isEmpty ? '' : '  -  $st'}';
  }

  /// ملصق لكل وحدة اتسلمت في الفاتورة (الصنف الموزون ملصق واحد). الصنف اللي ملوش باركود بيتخطى ويتقال.
  Future<void> _labels(Map<String, dynamic> p) async {
    final byId = {for (final i in items) i['id'] as int: i};
    final out = <LabelItem>[];
    final skipped = <String>[];
    for (final l in (p['lines'] as List)) {
      final it = byId[l['itemId']];
      final name = '${l['item']['name']}';
      final code = '${it?['barcode'] ?? ''}';
      if (it == null || code.isEmpty) { skipped.add(name); continue; }
      final weight = l['item']['unitType'] == 'WEIGHT';
      final copies = weight ? 1 : (l['qty'] as num).toInt().clamp(1, 500);
      out.add(LabelItem(name, code, it['pricePiasters'] as int, copies));
    }
    if (out.isEmpty) { toast(context, 'مفيش صنف في الفاتورة ليه باركود. اطبع ملصقاتهم من شاشة الأصناف (بتديهم باركود).', error: true); return; }
    try {
      await printLabels(out);
    } catch (_) {
      if (mounted) toast(context, 'تعذرت الطباعة. تأكد إن الطابعة متصلة وجرّب تاني.', error: true);
      return;
    }
    if (skipped.isNotEmpty && mounted) toast(context, 'اتخطّى ${skipped.length} صنف من غير باركود: ${skipped.join('، ')}. اطبع ملصقاتهم من شاشة الأصناف.');
  }

  /// بعد حفظ فاتورة الشراء: أصناف التكلفة الجديدة خلّت هامشها أقل من الحد. بيظهر للي يشوف التكلفة بس (السيرفر مابيبعتش المفتاح لغيره).
  Future<void> _marginHints(List hints) async {
    await showDialog(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setS) => AlertDialog(
      scrollable: true,
      title: const Text('سعر البيع محتاج مراجعة'),
      content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final h in hints)
          ListTile(key: Key('marginHint-${h['itemId']}'), dense: true, title: Text('${h['name']}'),
            subtitle: Text('سعر البيع الحالي ${fmtMoney(h['pricePiasters'])} يعمل هامش ${h['marginPct']}% بس. عدّله؟'),
            trailing: h['done'] == true ? const Icon(Icons.check, color: Colors.green) : TextButton(
              key: Key('marginFix-${h['itemId']}'),
              onPressed: () async {
                final r = await guard(ctx, () => widget.api.post('/items/bulk-price', {'ids': [h['itemId']], 'mode': 'ADD', 'value': (h['suggestedPricePiasters'] as int) - (h['pricePiasters'] as int), 'roundTo': 1, 'preview': false}));
                if (r != null) setS(() => h['done'] = true);
              }, child: Text('خليه ${fmtMoney(h['suggestedPricePiasters'])}'))),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('تمام'))],
    )));
  }

  List<Widget> _purchaseCells(dynamic p) {
    final st = '${p['status']}';
    final credit = (p['creditPiasters'] as int?) ?? 0;
    final Widget badge = st == 'VOID'
        ? StatusBadge('ملغاة', Tone.mute, dense: true)
        : st.contains('RETURN')
            ? StatusBadge(_status(st), Tone.warn, dense: true)
            : credit > 0
                ? StatusBadge('باقي ${fmtMoney(credit)}', Tone.bad, dense: true)
                : const StatusBadge('مدفوعة', Tone.ok, dense: true);
    return [
      Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(fmtInvNo(p['number']), maxLines: 1, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
        Text(_purchaseSubtitle(p), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: mutedText(context))),
      ]),
      MoneyCell(fmtMoney(p['totalPiasters']), bold: true, tone: st == 'VOID' ? Tone.mute : null),
      Center(child: badge),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Padding(padding: const EdgeInsets.all(12), child: Column(children: [
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        FilledButton.icon(key: const Key('newPurchase'), onPressed: _newInvoice, icon: const Icon(Icons.add), label: const Text('فاتورة شراء جديدة')),
        SizedBox(width: 130, child: TextField(key: const Key('qNumber'), controller: qNumber, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'رقم الفاتورة'), onSubmitted: (_) => _load())),
        SizedBox(width: 200, child: PartyPickField(key: const Key('qSupplier'), label: 'المورد', parties: suppliers, value: qSupplier,
          kind: 'SUPPLIER', api: widget.api, allLabel: 'الكل', onPick: (v) { setState(() => qSupplier = v); _load(); })),
        SizedBox(width: 170, child: DropdownButtonFormField<int?>(
          key: const Key('qItem'), initialValue: qItem, isExpanded: true, decoration: const InputDecoration(labelText: 'الصنف'),
          items: [const DropdownMenuItem<int?>(value: null, child: Text('الكل')), for (final i in items) DropdownMenuItem<int?>(value: i['id'] as int, child: Text(i['name'], overflow: TextOverflow.ellipsis))],
          onChanged: (v) { setState(() => qItem = v); _load(); },
        )),
        OutlinedButton.icon(onPressed: () async { final d = await _date('من'); if (d != null) { qFrom.text = d; _load(); } }, icon: const Icon(Icons.event), label: Text(qFrom.text.isEmpty ? 'من تاريخ' : qFrom.text)),
        OutlinedButton.icon(onPressed: () async { final d = await _date('إلى'); if (d != null) { qTo.text = d; _load(); } }, icon: const Icon(Icons.event), label: Text(qTo.text.isEmpty ? 'إلى تاريخ' : qTo.text)),
        if (qFrom.text.isNotEmpty || qTo.text.isNotEmpty || qNumber.text.isNotEmpty || qSupplier != null || qItem != null)
          TextButton(onPressed: () { setState(() { qNumber.clear(); qFrom.clear(); qTo.clear(); qSupplier = null; qItem = null; }); _load(); }, child: const Text('مسح البحث')),
      ]),
      const SizedBox(height: 8),
      Expanded(child: busy ? const Center(child: CircularProgressIndicator()) : list.isEmpty
          ? const Center(child: Text('مفيش فواتير شراء. اضغط «فاتورة شراء جديدة» أو غيّر البحث.', key: Key('emptyPurchases')))
          : Card(child: AlTable(
              cols: const [AlCol('الفاتورة', flex: 6), AlCol('الإجمالي', flex: 3, align: TextAlign.center), AlCol('الحالة', width: 104, align: TextAlign.center)],
              rowKeys: [for (final p in list) Key('purchase-${p['number']}')],
              onTap: (i) => _open(list[i]['number'] as int),
              rows: [for (final p in list) _purchaseCells(p)],
              footer: [Text('الإجمالي (${list.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                Text(fmtMoney(list.where((p) => '${p['status']}' != 'VOID').fold<int>(0, (a, p) => a + ((p['totalPiasters'] as num?) ?? 0).toInt())), textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, fontFeatures: [FontFeature.tabularFigures()])),
                const SizedBox()],
            ))),
    ]));
  }

  // ---- new invoice ----
  Future<void> _newInvoice() async {
    if (items.isEmpty) await _meta();
    final lines = <Map<String, dynamic>>[];
    int? supplierId;
    var paySource = 'CREDIT'; // the safe default: everything on the supplier's account
    int? payAccountId; // خزنة أو بنك مختار للدفع (paySource = ACCOUNT)
    // الحسابات المتاحة للدفع (خزنة/بنك). من غير صلاحية التقارير الشاشة بتشتغل من غير اختيار حساب.
    var payAccounts = <dynamic>[];
    try { final r = await widget.api.get('/accounts'); if (r is Map && r['accounts'] is List) payAccounts = r['accounts'] as List; } on ApiError { payAccounts = []; }
    final paid = TextEditingController();
    final supplierNo = TextEditingController(), charges = TextEditingController(), chargesLabel = TextEditingController();
    DateTime? dueDate;
    await showDialog(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
      final linesTotal = lines.fold<int>(0, (a, l) => a + (l['amountPiasters'] as int));
      final chargesNow = charges.text.trim().isEmpty ? 0 : (parseMoney(charges.text) ?? 0);
      final total = linesTotal + chargesNow;
      return AlertDialog(scrollable: true,
        title: const Text('فاتورة شراء جديدة'),
        content: SizedBox(width: 560, child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            key: const Key('pPaySource'), initialValue: paySource, decoration: const InputDecoration(labelText: 'الدفع'),
            items: [
              const DropdownMenuItem(value: 'CREDIT', child: Text('آجل على حساب المورد')),
              const DropdownMenuItem(value: 'DRAWER', child: Text('نقدي من درج الوردية')),
              const DropdownMenuItem(value: 'OUTSIDE', child: Text('من برّه الدرج أو بنك')),
              for (final a in payAccounts.whereType<Map>())
                DropdownMenuItem(value: 'ACC:${a['id']}', child: Text('من ${a['name']} (${a['typeName']}) — رصيد ${fmtMoney(a['balancePiasters'] ?? 0)}')),
            ],
            onChanged: (v) => setD(() {
              final value = v ?? 'CREDIT';
              if (value.startsWith('ACC:')) { paySource = 'ACCOUNT'; payAccountId = int.tryParse(value.substring(4)); }
              else { paySource = value; payAccountId = null; }
            }),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<int?>(
            key: const Key('pSupplier'), initialValue: supplierId, isExpanded: true, decoration: const InputDecoration(labelText: 'المورد (لازم لو فيه آجل)'),
            items: [const DropdownMenuItem<int?>(value: null, child: Text('نقدي من غير مورد')), for (final s in suppliers) DropdownMenuItem<int?>(value: s['id'] as int, child: Text(s['name'], overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setD(() => supplierId = v),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(key: const Key('pSupplierNo'), controller: supplierNo, decoration: const InputDecoration(labelText: 'رقم فاتورة المورد (الورقية)'))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton.icon(key: const Key('pDueDate'), onPressed: () async {
              final now = DateTime.now();
              final d = await showDatePicker(context: ctx, initialDate: dueDate ?? now, firstDate: DateTime(now.year - 1), lastDate: DateTime(now.year + 3));
              if (d != null) setD(() => dueDate = d);
            }, icon: const Icon(Icons.event), label: Text(dueDate == null ? 'تاريخ الاستحقاق' : 'الاستحقاق ${dueDate!.year}-${dueDate!.month.toString().padLeft(2, '0')}-${dueDate!.day.toString().padLeft(2, '0')}'))),
          ]),
          Row(children: [
            Expanded(child: TextField(key: const Key('pCharges'), controller: charges, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'مصاريف مضافة (نقل وأخرى)'), onChanged: (_) => setD(() {}))),
            const SizedBox(width: 8),
            Expanded(child: TextField(key: const Key('pChargesLabel'), controller: chargesLabel, decoration: const InputDecoration(labelText: 'اسم بند المصاريف'))),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: DropdownButtonFormField<int?>(
              key: const Key('pItem'), isExpanded: true, decoration: const InputDecoration(labelText: 'الصنف'),
              items: [for (final i in items.where((x) => !lines.any((l) => l['itemId'] == x['id']))) DropdownMenuItem<int?>(value: i['id'] as int, child: Text(i['name'], overflow: TextOverflow.ellipsis))],
              onChanged: (v) async {
                if (v == null) return;
                final it = items.firstWhere((x) => x['id'] == v);
                final isW = it['unitType'] == 'WEIGHT';
                final qtyT = TextEditingController(), costT = TextEditingController(text: fmtMoney((it['costPiasters'] as int?) ?? 0).replaceAll(',', '')), discT = TextEditingController();
                final ok = await showDialog<bool>(context: ctx, builder: (lctx) => AlertDialog(scrollable: true,
                  title: Text('${it['name']}'),
                  content: Column(mainAxisSize: MainAxisSize.min, children: [
                    TextField(key: const Key('pQty'), controller: qtyT, autofocus: true, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: isW ? 'الكمية بالكيلو' : 'الكمية')),
                    TextField(key: const Key('pCost'), controller: costT, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: isW ? 'تكلفة الكيلو' : 'تكلفة القطعة')),
                    TextField(key: const Key('pLineDisc'), controller: discT, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'خصم على السطر (اختياري)')),
                  ]),
                  actions: [TextButton(onPressed: () => Navigator.pop(lctx, false), child: const Text('إلغاء')), FilledButton(key: const Key('pAdd'), onPressed: () => Navigator.pop(lctx, true), child: const Text('إضافة'))],
                ));
                if (ok != true) return;
                final qty = isW ? parseGrams(qtyT.text) : int.tryParse(qtyT.text.trim());
                final cost = parseMoney(costT.text);
                if (qty == null || qty <= 0 || cost == null || cost < 0) { if (mounted) toast(context, 'الكمية أو التكلفة غير صحيحة. اكتب أرقام صحيحة.', error: true); return; }
                final gross = lineAmount(isW, cost, qty);
                final disc = discT.text.trim().isEmpty ? 0 : parseMoney(discT.text);
                if (disc == null || disc < 0 || disc > gross) { if (mounted) toast(context, 'خصم السطر غير صحيح. اكتب مبلغ من صفر لحد قيمة السطر.', error: true); return; }
                setD(() => lines.add({'itemId': v, 'name': it['name'], 'isWeight': isW, 'qty': qty, 'costPiasters': cost,
                  'lineDiscountPiasters': disc, 'amountPiasters': gross - disc}));
              },
            )),
          ]),
          const Divider(),
          for (var n = 0; n < lines.length; n++)
            ListTile(dense: true, key: Key('pLine-$n'),
              title: Text(lines[n]['name']),
              subtitle: Text('${fmtQty(lines[n]['isWeight'], lines[n]['qty'])} × ${fmtMoney(lines[n]['costPiasters'])}'
                '${(lines[n]['lineDiscountPiasters'] ?? 0) > 0 ? '  -  خصم ${fmtMoney(lines[n]['lineDiscountPiasters'])}' : ''}  =  ${fmtMoney(lines[n]['amountPiasters'])}'),
              trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => setD(() => lines.removeAt(n)))),
          if (lines.isNotEmpty) Text('إجمالي الأصناف: ${fmtMoney(linesTotal)}${chargesNow > 0 ? '  +  مصاريف ${fmtMoney(chargesNow)}' : ''}  =  ${fmtMoney(total)}',
            key: const Key('pTotal'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
          if (paySource != 'CREDIT') TextField(key: const Key('pPaid'), controller: paid, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'المدفوع الآن (اتركه فاضي = كامل)', hintText: 'كامل')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(key: const Key('pSave'), onPressed: () async {
            if (lines.isEmpty) { toast(ctx, 'الفاتورة فاضية. أضف صنف واحد على الأقل.', error: true); return; }
            int? paidP;
            if (paySource != 'CREDIT' && paid.text.trim().isNotEmpty) {
              paidP = parseMoney(paid.text);
              if (paidP == null || paidP < 0) { toast(ctx, 'المدفوع غير صحيح. اكتب أرقام فقط مثل 250 أو 250.50.', error: true); return; }
            }
            final ch = charges.text.trim().isEmpty ? 0 : parseMoney(charges.text);
            if (ch == null || ch < 0) { toast(ctx, 'المصاريف المضافة غير صحيحة. اكتب مبلغ بالأرقام أو سيبها فاضية.', error: true); return; }
            // قبل الحفظ: ملخص قصير «كام صنف سعر بيعه هيتغير» بعد الاستلام (الحساب على السيرفر)
            final preview = await guard(ctx, () => widget.api.post('/purchases/price-preview', {
              'chargesPiasters': ch,
              'lines': [for (final l in lines) {'itemId': l['itemId'], 'qty': l['qty'], 'costPiasters': l['costPiasters'], 'lineDiscountPiasters': l['lineDiscountPiasters'] ?? 0}],
            }));
            // لو المعاينة نفسها فشلت، الفاتورة تتحفظ عادي: الملخص معلومة مش شرط
            if (preview is Map && ctx.mounted) {
              final count = (preview['count'] as num?)?.toInt() ?? 0;
              if (count > 0) {
                final changes = (preview['changes'] as List?) ?? const [];
                final ok = await showDialog<bool>(context: ctx, builder: (c2) => AlertDialog(scrollable: true,
                  title: Text('$count صنف سعر بيعه هيتغير'),
                  content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('بعد الاستلام، البرنامج بيعيد حساب سعر البيع من التكلفة الجديدة للأصناف اللي سعرها محسوب من النسبة:'),
                    const SizedBox(height: 8),
                    for (final x in changes.take(5)) Text('• ${x['name']}: ${fmtMoney(x['oldPricePiasters'])} ← ${fmtMoney(x['newPricePiasters'])}', key: Key('priceChange-${x['itemId']}')),
                    if (count > 5) Text('و${count - 5} صنف كمان.', style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 6),
                    const Text('الأصناف اللي سعرها متعدل بإيد مش هتتغير.', style: TextStyle(fontSize: 12)),
                  ]),
                  actions: [TextButton(key: const Key('priceChangesCancel'), onPressed: () => Navigator.pop(c2, false), child: const Text('إلغاء')),
                    FilledButton(key: const Key('priceChangesOk'), onPressed: () => Navigator.pop(c2, true), child: const Text('كمّل الحفظ'))]));
                if (ok != true) return;
              }
            }
            final r = await guard(ctx, () => widget.api.post('/purchases', {
              'supplierId': supplierId, 'paidPiasters': paidP, 'paySource': paySource,
              if (payAccountId != null) 'paidFromAccountId': payAccountId,
              'supplierInvoiceNo': supplierNo.text.trim(), 'chargesPiasters': ch, 'chargesLabel': chargesLabel.text.trim(),
              if (dueDate != null) 'dueDate': '${dueDate!.year}-${dueDate!.month.toString().padLeft(2, '0')}-${dueDate!.day.toString().padLeft(2, '0')}',
              'lines': [for (final l in lines) {'itemId': l['itemId'], 'qty': l['qty'], 'costPiasters': l['costPiasters'], 'lineDiscountPiasters': l['lineDiscountPiasters'] ?? 0}],
            }));
            if (r != null && ctx.mounted) {
              Navigator.pop(ctx); toast(context, 'اتحفظت فاتورة الشراء ${fmtInvNo(r['number'])}.'); _load();
              final hints = (r['marginHints'] as List?) ?? const [];
              if (hints.isNotEmpty && mounted) await _marginHints(hints);
            }
          }, child: const Text('حفظ الفاتورة')),
        ],
      );
    }));
  }

  // ---- detail: return / void ----
  Future<void> _open(int number) async {
    final p = await guard(context, () => widget.api.get('/purchases/$number'));
    if (p == null || !mounted) return;
    await showDialog(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: Text('فاتورة شراء ${fmtInvNo(number)}'),
      content: SizedBox(width: 520, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('التاريخ: ${fmtWhen(p['at'])}'),
        if (p['supplier'] != null) Text('المورد: ${p['supplier']['name']}'),
        if (p['supplierInvoiceNo'] != null && '${p['supplierInvoiceNo']}'.isNotEmpty) Text('رقم فاتورة المورد: ${p['supplierInvoiceNo']}'),
        if (p['dueDate'] != null) Text('تاريخ الاستحقاق: ${'${p['dueDate']}'.substring(0, 10)}'),
        if (((p['chargesPiasters'] as int?) ?? 0) > 0) Text('مصاريف مضافة${(p['chargesLabel'] ?? '').toString().isEmpty ? '' : ' (${p['chargesLabel']})'}: ${fmtMoney(p['chargesPiasters'])}'),
        Text('الإجمالي: ${fmtMoney(p['totalPiasters'])}  -  المدفوع: ${fmtMoney(p['paidPiasters'])}  -  الباقي: ${fmtMoney(p['creditPiasters'])}'),
        Text('الدفع: ${'${p['paySource']}' == 'DRAWER' ? 'نقدي من درج الوردية' : '${p['paySource']}' == 'CREDIT' ? 'آجل على حساب المورد' : '${p['paySource']}' == 'ACCOUNT' ? 'من حساب (خزنة/بنك)' : 'من برّه الدرج أو بنك'}'),
        if ('${p['status']}' != 'POSTED') Text(_status('${p['status']}'), style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.red)),
        if (p['voidReason'] != null) Text('سبب الإلغاء: ${p['voidReason']}'),
        const Divider(),
        for (final l in (p['lines'] as List)) ListTile(dense: true,
          title: Text(l['item']['name']),
          subtitle: Text('${fmtQty(l['item']['unitType'] == 'WEIGHT', l['qty'])} × ${fmtMoney(l['unitCostPiasters'])}'
            '${((l['lineDiscountPiasters'] as int?) ?? 0) > 0 ? '  -  خصم ${fmtMoney(l['lineDiscountPiasters'])}' : ''}'
            '${(l['returnedQty'] as int) > 0 ? '  -  اترجع ${fmtQty(l['item']['unitType'] == 'WEIGHT', l['returnedQty'])}' : ''}'),
          trailing: Text(fmtMoney(l['amountPiasters']))),
      ])),
      actions: [
        OutlinedButton(key: const Key('purchaseLabels'), onPressed: () => _labels(p), child: const Text('اطبع ملصقات الفاتورة')),
        if ('${p['status']}' == 'POSTED' || '${p['status']}' == 'PARTIALLY_RETURNED')
          OutlinedButton(key: const Key('purchaseReturn'), onPressed: () { Navigator.pop(ctx); _return(number, p); }, child: const Text('مرتجع')),
        if ('${p['status']}' == 'POSTED' && widget.api.can('void_inv'))
          OutlinedButton(key: const Key('purchaseVoid'), onPressed: () { Navigator.pop(ctx); _void(number); }, child: const Text('إلغاء الفاتورة')),
        FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('تم')),
      ],
    ));
  }

  Future<void> _return(int number, Map<String, dynamic> p) async {
    final reason = TextEditingController();
    final qtys = {for (final l in (p['lines'] as List)) l['id'] as int: TextEditingController(text: '${(l['qty'] as int) - (l['returnedQty'] as int)}')};
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: Text('مرتجع شراء - فاتورة ${fmtInvNo(number)}'),
      content: SizedBox(width: 480, child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('اكتب الكمية الراجعة لكل صنف (صفر = مش راجع):'),
        for (final l in (p['lines'] as List))
          TextField(key: Key('retQty-${l['id']}'), controller: qtys[l['id']], keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: '${l['item']['name']}${l['item']['unitType'] == 'WEIGHT' ? ' (بالجرام)' : ''} - المتبقي ${(l['qty'] as int) - (l['returnedQty'] as int)}')),
        TextField(key: const Key('retReason'), controller: reason, decoration: const InputDecoration(labelText: 'السبب')),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(key: const Key('retSave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ المرتجع'))],
    ));
    if (ok != true || !mounted) return;
    final lines = <Map<String, dynamic>>[];
    for (final l in (p['lines'] as List)) {
      final q = int.tryParse(qtys[l['id']]!.text.trim()) ?? -1;
      if (q < 0) { toast(context, 'كمية «${l['item']['name']}» غير صحيحة. اكتب عدد صحيح من صفر للمتبقي.', error: true); return; }
      if (q > 0) lines.add({'purchaseLineId': l['id'], 'qty': q});
    }
    if (lines.isEmpty) { toast(context, 'كل الكميات صفر. اكتب كمية راجعة لصنف واحد على الأقل.', error: true); return; }
    final r = await guard(context, () => widget.api.post('/purchases/$number/return', {'reason': reason.text, 'lines': lines}));
    if (r != null) { toast(context, 'اتسجل المرتجع ${fmtInvNo(r['returnNumber'])}.'); _load(); }
  }

  Future<void> _void(int number) async {
    final reason = await ask(context, 'إلغاء فاتورة شراء ${fmtInvNo(number)}', label: 'سبب الإلغاء (إجباري)');
    if (reason == null || !mounted) return;
    final r = await guard(context, () => widget.api.post('/purchases/$number/void', {'reason': reason}));
    if (r != null) { toast(context, 'اتلغت الفاتورة ورجعت بضاعتها.'); _load(); }
  }
}
