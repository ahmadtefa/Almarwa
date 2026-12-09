import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import '../print_actions.dart';
import '../receipts.dart';
import '../printing_pdf.dart';
import 'ui.dart';

const returnReasons = ['عيب في الصنف', 'تغيير رأي', 'صنف غلط', 'تالف', 'أخرى'];

/// Invoice number from what was typed or scanned: "123" or the receipt barcode "S123".
int? parseInvoiceNumber(String t) {
  final m = RegExp(r'^\s*[Ss]?\s*(\d{1,9})\s*$').firstMatch(t.replaceAllMapped(RegExp('[٠-٩]'), (x) => '${'٠١٢٣٤٥٦٧٨٩'.indexOf(x[0]!)}'));
  return m == null ? null : int.parse(m.group(1)!);
}

/// Cashier side-panel returns screen: find the receipt, tick what comes back, pick reason and refund, confirm.
class ReturnsScreen extends StatefulWidget {
  const ReturnsScreen({super.key, required this.api, required this.shop, this.initial, this.print});
  final Api api;
  final ShopInfo shop;
  final int? initial;
  /// Test hook: replaces the real printer.
  final Future<void> Function(ReceiptData)? print;
  @override
  State<ReturnsScreen> createState() => _ReturnsScreenState();
}

class _ReturnsScreenState extends State<ReturnsScreen> {
  final box = TextEditingController();
  final focus = FocusNode();
  Map<String, dynamic>? sale;
  final Map<int, int> pick = {}; // saleLineId -> qty (pieces or grams)
  String reason = returnReasons.first, method = 'SAME';
  bool damaged = false, busy = false;
  Map<String, dynamic>? done;
  List<ReceiptLine> doneLines = [];
  int? clientSeq;
  // the day's receipts, newest sale first: the cashier picks one instead of typing its number
  DateTime day = DateTime.now();
  List<Map<String, dynamic>> daySales = [];
  bool dayBusy = false;
  bool _autoPicked = false;

  @override
  void initState() {
    super.initState();
    if (widget.initial != null) { box.text = '${widget.initial}'; WidgetsBinding.instance.addPostFrameCallback((_) => _find()); }
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDay());
  }

  @override
  void dispose() { box.dispose(); focus.dispose(); super.dispose(); }

  String get _dayParam => '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

  /// The receipts of [day], newest first. One receipt on the day picks itself: the cashier does not choose from a list of one.
  Future<void> _loadDay() async {
    setState(() => dayBusy = true);
    final r = await guard(context, () => widget.api.get('/sales/for-return?date=$_dayParam'));
    if (!mounted) return;
    final rows = r is List ? r.map((e) => Map<String, dynamic>.from(e as Map)).toList() : <Map<String, dynamic>>[];
    setState(() { daySales = rows; dayBusy = false; });
    // One receipt on the day picks itself, unless the customer already brought all of it back: then there is
    // nothing to return and the screen would open on an empty receipt.
    if (!_autoPicked && rows.length == 1 && sale == null && done == null && rows.first['fullyReturned'] != true) {
      _autoPicked = true;
      box.text = '${rows.first['number']}';
      await _find();
    }
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final picked = await showDatePicker(context: context, initialDate: day, firstDate: DateTime(now.year - 3), lastDate: now, helpText: 'فواتير يوم');
    if (picked == null || !mounted) return;
    setState(() { day = picked; _autoPicked = false; });
    await _loadDay();
  }

  Future<void> _open(int number) async {
    box.text = '$number';
    await _find();
  }

  Future<void> _find() async {
    final n = parseInvoiceNumber(box.text);
    if (n == null) { toast(context, 'رقم الفاتورة غير صحيح. اكتب الرقم المطبوع على الإيصال أو امسح باركود الإيصال.', error: true); return; }
    final r = await guard(context, () => widget.api.get('/sales/$n'));
    if (!mounted) return;
    if (r == null) {
      if (widget.api.token != null) toast(context, 'الفاتورة رقم $n مش موجودة. راجع الرقم على الإيصال.', error: true);
      return;
    }
    setState(() { sale = r as Map<String, dynamic>; pick.clear(); done = null; damaged = false; method = 'SAME'; clientSeq = DateTime.now().microsecondsSinceEpoch; });
  }

  List<Map<String, dynamic>> get lines => (sale!['lines'] as List).cast<Map<String, dynamic>>();
  /// What is still returnable on one line. A scale cannot weigh the last gram: a remainder the customer cannot hand
  /// back counts as nothing, so a line sold 2.500 and returned 1.000 then 1.499 is finished, not left with 0.001.
  int _remaining(Map<String, dynamic> l) {
    final left = (l['qty'] as int) - (l['returnedQty'] as int);
    final slack = _isW(l) ? 1 : 0;
    return left > slack ? left : 0;
  }
  bool _isW(Map<String, dynamic> l) => l['item']['unitType'] == 'WEIGHT';
  int _net(Map<String, dynamic> l) => lineAmount(_isW(l), l['unitPricePiasters'], l['qty']) - (l['lineDiscountPiasters'] as int);

  /// Expected refund shown before confirming (the server settles the exact piasters).
  int get estimate {
    final nets = [for (final l in lines) _net(l)];
    final sub = nets.fold(0, (a, b) => a + b);
    final disc = sale!['discountPiasters'] as int;
    var cum = 0, prev = 0, total = 0;
    for (var i = 0; i < lines.length; i++) {
      cum += nets[i];
      final share = sub > 0 ? (disc * cum / sub).round() : 0;
      final after = nets[i] - (share - prev);
      prev = share;
      final q = pick[lines[i]['id']];
      if (q != null) total += q == lines[i]['qty'] ? after : (after * q / (lines[i]['qty'] as int)).round();
    }
    return total;
  }

  Future<void> _confirm({Map<String, String>? approver}) async {
    if (pick.isEmpty) return;
    setState(() => busy = true);
    try {
      final r = await widget.api.post('/sales/${sale!['number']}/return', {
        'lines': [for (final e in pick.entries) {'saleLineId': e.key, 'qty': e.value}],
        'reason': reason, 'method': method, 'damaged': damaged, 'clientKey': 'ret-${sale!['number']}-$clientSeq',
        if (approver != null) 'approver': approver,
      });
      final named = <ReceiptLine>[];
      for (final e in pick.entries) {
        final l = lines.firstWhere((x) => x['id'] == e.key);
        final per = (r['lines'] as List).cast<Map<String, dynamic>>().firstWhere((x) => x['saleLineId'] == e.key, orElse: () => {'amountPiasters': 0});
        named.add(ReceiptLine('${l['item']['name']}${l['unitName'] != null ? ' (${l['unitName']})' : ''}', fmtQty(_isW(l), e.value), l['unitPricePiasters'], per['amountPiasters'] as int));
      }
      setState(() { done = r as Map<String, dynamic>; doneLines = named; });
      _loadDay();
      _print(auto: true);
    } on ApiError catch (e) {
      if (e.status == 403 && e.message.contains('موافقة')) {
        if (mounted) await _approve(e.message);
      } else if (mounted) {
        toast(context, e.message, error: true);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _approve(String why) async {
    final u = TextEditingController(), p = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(scrollable: true, 
      title: const Text('محتاج موافقة مدير'),
      content: SizedBox(width: 360, child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(why),
        const SizedBox(height: 8),
        TextField(key: const Key('apUser'), controller: u, autofocus: true, decoration: const InputDecoration(labelText: 'اسم المدير أو المالك')),
        const SizedBox(height: 8),
        TextField(key: const Key('apPass'), controller: p, obscureText: true, decoration: const InputDecoration(labelText: 'كلمة المرور'), onSubmitted: (_) => Navigator.pop(c, true)),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')), FilledButton(key: const Key('apOk'), onPressed: () => Navigator.pop(c, true), child: const Text('موافقة'))],
    ));
    if (ok == true && mounted) await _confirm(approver: {'username': u.text.trim(), 'password': p.text});
  }

  Future<void> _print({bool auto = false}) async {
    if (done == null) return;
    final data = receiptFromReturn(done!, doneLines, widget.shop, cashier: widget.api.name, reprint: !auto);
    try {
      if (widget.print != null) { await widget.print!(data); return; }
      final pp = await PrintPrefs.load();
      if (auto && !pp.autoPrint) return;
      await printReceipt(data, prefs: pp, silent: auto);
    } catch (_) {
      if (mounted) toast(context, 'تعذرت الطباعة. تأكد إن الطابعة متصلة وجرّب «طباعة إيصال المرتجع».', error: true);
    }
  }

  Future<void> _reprintSale() async {
    try {
      final data = receiptFromSale(sale!, widget.shop, reprint: true);
      if (widget.print != null) { await widget.print!(data); return; }
      await printReceipt(data, silent: false);
    } catch (_) {
      if (mounted) toast(context, 'تعذرت الطباعة. تأكد إن الطابعة متصلة وجرّب تاني.', error: true);
    }
  }

  Future<void> _qty(Map<String, dynamic> l) async {
    final isW = _isW(l);
    final t = await ask(context, 'كمية المرتجع - ${l['item']['name']}${l['unitName'] != null ? ' (${l['unitName']})' : ''}', label: isW ? 'بالكيلو (المتبقي ${fmtQty(true, _remaining(l))})' : 'العدد (المتبقي ${_remaining(l)})', initial: fmtQty(isW, pick[l['id']] ?? _remaining(l)));
    if (t == null) return;
    final q = isW ? parseGrams(t) : int.tryParse(t.trim());
    if (q == null || q <= 0 || q > _remaining(l)) {
      if (mounted) toast(context, 'الكمية غير صحيحة. اكتب رقم أكبر من صفر ولا يزيد عن المتبقي ${fmtQty(isW, _remaining(l))}.', error: true);
      return;
    }
    setState(() => pick[l['id']] = q);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('مرتجع'), leading: IconButton(key: const Key('backToSale'), tooltip: 'رجوع للبيع', icon: const Icon(Icons.arrow_forward), onPressed: () => Navigator.pop(context))),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: ListView(padding: const EdgeInsets.all(16), children: [
        Card(child: Padding(padding: const EdgeInsets.all(12), child: Row(children: [
          Expanded(child: TextField(key: const Key('invoiceNo'), controller: box, focusNode: focus, autofocus: true, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'رقم الفاتورة أو امسح باركود الإيصال', prefixIcon: Icon(Icons.qr_code_scanner)), onSubmitted: (_) => _find())),
          const SizedBox(width: 8),
          FilledButton(key: const Key('findInvoice'), onPressed: _find, child: const Text('بحث')),
        ]))),
        if (sale == null && done == null) ..._dayList(cs),
        if (sale != null && done == null) ..._invoice(cs),
        if (done != null) ..._doneView(cs),
      ]))),
    );
  }

  /// Today's receipts, newest sale first: number, time and total on one row, and a tap opens the receipt.
  List<Widget> _dayList(ColorScheme cs) {
    final today = DateTime.now();
    final isToday = day.year == today.year && day.month == today.month && day.day == today.day;
    final label = isToday ? 'فواتير النهارده' : 'فواتير يوم ${day.day}/${day.month}/${day.year}';
    return [
      const SizedBox(height: 8),
      Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
          title: Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: const Text('من الأحدث للأقدم. اضغط على الفاتورة ترجع منها.'),
          trailing: IconButton(key: const Key('retPickDay'), tooltip: 'اختار يوم تاني', icon: const Icon(Icons.calendar_month), onPressed: dayBusy ? null : _pickDay),
        ),
        const Divider(height: 1),
        if (dayBusy) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
        if (!dayBusy && daySales.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('مفيش فواتير في اليوم ده. اكتب رقم الفاتورة فوق لو معاك الإيصال.', key: Key('retNoSales'))),
        if (!dayBusy)
          for (final s in daySales)
            ListTile(
              key: Key('retSale-${s['number']}'),
              leading: CircleAvatar(backgroundColor: cs.primaryContainer, child: Text('${s['number']}', style: const TextStyle(fontSize: 11))),
              title: Text('فاتورة ${fmtInvNo(s['number'])} - ${fmtMoney(s['totalPiasters'])}', style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('${_clock(DateTime.parse('${s['at']}').toLocal())} · ${s['lineCount']} صنف'
                  '${s['fullyReturned'] == true ? ' · اترجعت بالكامل' : (s['returned'] == true ? ' · اترجع جزء منها' : '')}'),
              trailing: s['fullyReturned'] == true ? const Icon(Icons.block, size: 18) : const Icon(Icons.chevron_left),
              onTap: () {
                if (s['fullyReturned'] == true) {
                  toast(context, 'الفاتورة دي اترجعت بالكامل. مفيش حاجة تترجع منها.', error: true);
                  return;
                }
                _open(s['number'] as int);
              },
            ),
      ])),
    ];
  }

  String _clock(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'ص' : 'م'}';
  }

  List<Widget> _invoice(ColorScheme cs) {
    final left = lines.any((l) => _remaining(l) > 0);
    return [
      const SizedBox(height: 8),
      Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
          title: Text('فاتورة رقم ${fmtInvNo(sale!['number'])} - ${fmtMoney(sale!['totalPiasters'])}', style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text('${sale!['status'] == 'POSTED' ? '' : (sale!['status'] == 'RETURNED' ? 'اترجعت بالكامل. ' : 'اترجع جزء منها. ')}الكاشير: ${(sale!['user'] as Map?)?['fullName'] ?? ''}'),
          trailing: TextButton.icon(key: const Key('reprintSale'), onPressed: _reprintSale, icon: const Icon(Icons.print), label: const Text('نسخة من الفاتورة')),
        ),
        const Divider(height: 1),
        if (!left) const Padding(padding: EdgeInsets.all(16), child: Text('كل أصناف الفاتورة دي اترجعت قبل كده. مفيش حاجة تتعمل.')),
        for (final l in lines)
          if (_remaining(l) > 0)
            ListTile(
              key: Key('rl-${l['id']}'),
              leading: Checkbox(value: pick.containsKey(l['id']), onChanged: (v) => setState(() { if (v == true) { pick[l['id']] = _remaining(l); } else { pick.remove(l['id']); } })),
              title: Text('${l['item']['name']}${l['unitName'] != null ? ' (${l['unitName']})' : ''}'),
              subtitle: Text('اتباع ${fmtQty(_isW(l), l['qty'])}${(l['returnedQty'] as int) > 0 ? ' - اترجع ${fmtQty(_isW(l), l['returnedQty'])}' : ''} × ${fmtMoney(l['unitPricePiasters'])}'),
              trailing: pick.containsKey(l['id']) ? OutlinedButton(key: Key('rq-${l['id']}'), onPressed: () => _qty(l), child: Text('الكمية ${fmtQty(_isW(l), pick[l['id']]!)}')) : null,
              onTap: () => setState(() { if (pick.containsKey(l['id'])) { pick.remove(l['id']); } else { pick[l['id']] = _remaining(l); } }),
            ),
        if (left) Padding(padding: const EdgeInsets.all(8), child: Align(alignment: AlignmentDirectional.centerStart, child: TextButton(key: const Key('pickAll'), onPressed: () => setState(() { for (final l in lines) { if (_remaining(l) > 0) pick[l['id']] = _remaining(l); } }), child: const Text('رجّع الكل')))),
      ])),
      if (left) ...[
        const SizedBox(height: 8),
        Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DropdownButtonFormField<String>(key: const Key('reason'), initialValue: reason, decoration: const InputDecoration(labelText: 'السبب'), items: [for (final r in returnReasons) DropdownMenuItem(value: r, child: Text(r))], onChanged: (v) => setState(() { reason = v ?? reason; if (reason == 'تالف') damaged = true; })),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(key: const Key('method'), initialValue: method, decoration: const InputDecoration(labelText: 'رد المبلغ'), items: const [DropdownMenuItem(value: 'SAME', child: Text('زي طريقة الدفع')), DropdownMenuItem(value: 'CASH', child: Text('نقدي')), DropdownMenuItem(value: 'CARD', child: Text('كارت'))], onChanged: (v) => setState(() => method = v ?? method)),
          CheckboxListTile(key: const Key('damaged'), value: damaged, onChanged: (v) => setState(() => damaged = v ?? false), title: const Text('الصنف تالف (ما يرجعش للمخزون)'), controlAffinity: ListTileControlAffinity.leading),
        ]))),
        const SizedBox(height: 8),
        SizedBox(height: 56, child: FilledButton(
          key: const Key('confirmReturn'),
          onPressed: pick.isEmpty || busy ? null : () => _confirm(),
          child: Text(pick.isEmpty ? 'اختار الأصناف اللي هترجع' : 'تأكيد رد ${fmtMoney(estimate)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        )),
      ],
    ];
  }

  List<Widget> _doneView(ColorScheme cs) => [
        const SizedBox(height: 8),
        Card(color: cs.primaryContainer, child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('اتسجل المرتجع رقم ${fmtInvNo(done!['returnNumber'])} عن الفاتورة ${fmtInvNo(done!['number'])}', key: const Key('returnDone'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Text('رجّع للعميل: ${fmtMoney(done!['refundPiasters'])}', style: const TextStyle(fontSize: 20)),
          if ((done!['refundCashPiasters'] as int) > 0) Text('نقدي من الدرج: ${fmtMoney(done!['refundCashPiasters'])}', key: const Key('refundCash')),
          if ((done!['refundCardPiasters'] as int) > 0) Text('على الكارت (من الماكينة): ${fmtMoney(done!['refundCardPiasters'])}', key: const Key('refundCard')),
        ]))),
        const SizedBox(height: 8),
        Row(children: [
          OutlinedButton.icon(key: const Key('printReturn'), onPressed: () => _print(), icon: const Icon(Icons.print), label: const Text('طباعة إيصال المرتجع')),
          const SizedBox(width: 8),
          FilledButton(key: const Key('doneBack'), onPressed: () => Navigator.pop(context), child: const Text('رجوع للبيع')),
        ]),
      ];
}
