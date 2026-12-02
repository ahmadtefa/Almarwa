import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';
import 'ui.dart';

/// Close result: amounts shown unless the owner hid the drawer from cashiers (then only MATCH/SHORT/OVER).
String shiftResultText(Map<String, dynamic> r, int counted) {
  if (r['differencePiasters'] is int) {
    final d = r['differencePiasters'] as int;
    return 'المتوقع ${fmtMoney(r['expectedPiasters'])} - المعدود ${fmtMoney(counted)} - ${d == 0 ? 'مظبوط' : d > 0 ? 'زيادة ${fmtMoney(d)}' : 'عجز ${fmtMoney(-d)}'}';
  }
  return switch (r['result']) {
    'MATCH' => 'الدرج مظبوط. اتقفلت الوردية.',
    'SHORT' => 'في عجز في الدرج. اتقفلت الوردية واتسجل الفرق لصاحب المحل.',
    _ => 'في زيادة في الدرج. اتقفلت الوردية واتسجل الفرق لصاحب المحل.',
  };
}

class ShiftScreen extends StatefulWidget {
  const ShiftScreen({super.key, required this.api});
  final Api api;
  @override
  State<ShiftScreen> createState() => _ShiftScreenState();
}

class _ShiftScreenState extends State<ShiftScreen> {
  Map<String, dynamic>? lastClose; // the close answer, so the printed sheet carries the counted and the difference
  Map<String, dynamic>? shift;
  List<dynamic> others = [];
  bool loaded = false;
  String? result;
  List<dynamic> moves = [];
  Map<String, dynamic>? sum; // totals of the open shift (null when hidden by the owner or no shift)

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    final s = await guard(context, () => widget.api.get('/shift'));
    List<dynamic> o = [];
    if (widget.api.can('shifts_all')) { o = ((await guard(context, () => widget.api.get('/shifts/open'))) as List?) ?? []; }
    Map<String, dynamic>? sm;
    if (s is Map<String, dynamic>) {
      try { final r = await widget.api.get('/shift/summary'); if (r is Map<String, dynamic> && r['expectedPiasters'] != null) sm = r; } on ApiError catch (_) { /* owner hid it from cashiers: show nothing */ }
    }
    List<dynamic> mv = [];
    if (s is Map<String, dynamic> && widget.api.can('shifts_all')) { mv = ((await guard(context, () => widget.api.get('/shift/drawer'))) as List?) ?? []; }
    if (mounted) setState(() { moves = mv; sum = sm; shift = s is Map<String, dynamic> ? s : null; others = o.where((x) => x['id'] != (s is Map ? s['id'] : null)).toList(); loaded = true; });
  }

  Future<void> _open() async {
    final s = await ask(context, 'فتح وردية', label: 'الفكة الموجودة في الدرج', initial: '0');
    final v = parseMoney(s ?? '');
    if (v == null) { if (s != null && mounted) toast(context, 'المبلغ غير صحيح. اكتب أرقام فقط.', error: true); return; }
    await guard(context, () => widget.api.post('/shift/open', {'floatPiasters': v}));
    result = null;
    _load();
  }

  Future<void> _close() async {
    final s = await ask(context, 'قفل الوردية', label: 'الفلوس اللي عديتها في الدرج');
    final v = parseMoney(s ?? '');
    if (v == null) { if (s != null && mounted) toast(context, 'المبلغ غير صحيح. اكتب أرقام فقط.', error: true); return; }
    final r = await guard(context, () => widget.api.post('/shift/close', {'countedPiasters': v}));
    if (r != null) {
      result = shiftResultText(r as Map<String, dynamic>, v);
      lastClose = r;
    }
    _load();
  }

  Future<void> _move(String kind) async {
    final isIn = kind == 'IN';
    final amount = await ask(context, isIn ? 'إيداع في الدرج' : 'سحب من الدرج', label: 'المبلغ', number: true);
    final v = parseMoney(amount ?? '');
    if (v == null || v <= 0) { if (amount != null && mounted) toast(context, 'المبلغ غير صحيح. اكتب أرقام أكبر من صفر.', error: true); return; }
    if (!mounted) return;
    final why = await ask(context, isIn ? 'سبب الإيداع' : 'سبب السحب', label: isIn ? 'مثلاً: فكة من البنك' : 'مثلاً: سلفة، دفع لمورد');
    if ((why ?? '').trim().length < 2) { if (why != null && mounted) toast(context, 'السبب مطلوب. اكتب سبب الحركة.', error: true); return; }
    final r = await guard(context, () => widget.api.post('/shift/drawer', {'kind': kind, 'amountPiasters': v, 'reason': why!.trim()}));
    if (r != null && mounted) toast(context, isIn ? 'اتسجل الإيداع.' : 'اتسجل السحب.');
    _load();
  }

  Future<void> _openDrawer() async {
    final r = await guard(context, () => widget.api.post('/drawer/open', {}));
    if (r != null && mounted) toast(context, 'اتفتح الدرج.');
  }

  /// The shift figures on paper, from this screen, A4 or A5 as chosen in Settings.
  Future<void> _printShift() async {
    final m = sum;
    if (m == null) return;
    try {
      final pp = await PrintPrefs.load();
      final shop = await widget.api.get('/settings');
      final lg = await widget.api.get('/settings/logo').catchError((_) => <String, dynamic>{});
      await printSheet('shift-close', () => buildShiftPdf(shop: '${(shop as Map)['shopName']}', logo: decodeLogo('${(lg as Map)['data'] ?? ''}'),
        period: shift == null ? '' : 'من ${fmtWhen(shift!['openedAt'])}',
        summary: m, countedPiasters: lastClose?['countedPiasters'] as int?, differencePiasters: lastClose?['differencePiasters'] as int?, paperKind: pp.paperKind));
    } catch (_) {
      if (mounted) toast(context, 'تعذرت الطباعة. تأكد من الطابعة وجرّب تاني.', error: true);
    }
  }

  Widget _summaryCard(Map<String, dynamic> m) {
    Widget row(String k, dynamic v, {bool bold = false, String? key}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(k, style: TextStyle(fontWeight: bold ? FontWeight.bold : null, fontSize: bold ? 18 : 15))),
            Text(fmtMoney(v as int), key: key == null ? null : Key(key), style: TextStyle(fontWeight: bold ? FontWeight.bold : null, fontSize: bold ? 20 : 15)),
          ]));
    return Card(
      key: const Key('shiftSummary'),
      child: SizedBox(width: 380, child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('ملخص الوردية (${m['salesCount']} فاتورة)', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
          IconButton(key: const Key('printShift'), tooltip: 'اطبع ملخص الوردية', icon: const Icon(Icons.print_outlined, size: 20), onPressed: _printShift),
        ]),
        const Divider(),
        row('إجمالي المبيعات', m['salesTotalPiasters'], key: 'sumTotal'),
        row('مبيعات نقدي (بعد الباقي للعميل)', m['cashSalesPiasters']),
        row('مبيعات كارت', m['cardSalesPiasters']),
        if ((m['creditSalesPiasters'] as int) > 0) row('مبيعات آجل', m['creditSalesPiasters']),
        const Divider(),
        row('الفكة اللي فتحت بيها', m['floatPiasters']),
        if ((m['cashRefundsPiasters'] as int) > 0) row('مرتجعات نقدي (خارجة من الدرج)', -(m['cashRefundsPiasters'] as int)),
        if ((m['drawerExpensesPiasters'] as int) > 0) row('مصروفات من الدرج', -(m['drawerExpensesPiasters'] as int)),
        if (((m['drawerInPiasters'] ?? 0) as num) > 0) row('إيداع في الدرج', (m['drawerInPiasters'] as num).toInt(), key: 'sumDrawerIn'),
        if (((m['drawerOutPiasters'] ?? 0) as num) > 0) row('سحب من الدرج', -((m['drawerOutPiasters'] as num).toInt()), key: 'sumDrawerOut'),
        if (((m['drawerPurchasesPiasters'] ?? 0) as num) > 0) row('مشتريات من الدرج', -((m['drawerPurchasesPiasters'] as num).toInt())),
        if ((m['customerSupplierCashPiasters'] as int) != 0) row('دفعات عملاء وموردين نقدي', m['customerSupplierCashPiasters']),
        const Divider(),
        row('المفروض يكون في الدرج', m['expectedPiasters'], bold: true, key: 'sumExpected'),
      ]))),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!loaded) return const Center(child: CircularProgressIndicator());
    return Center(
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(shift == null ? 'مفيش وردية مفتوحة' : 'وردية مفتوحة من ${fmtWhen(shift!['openedAt'])}', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 16),
        if (shift != null && sum != null) _summaryCard(sum!),

        // Opening your own shift is selling; a user who only closes other people's
        // shifts (shifts_all) sees the screen without a button that would refuse him.
        if (shift == null && widget.api.can('sell')) FilledButton(key: const Key('openShift'), onPressed: _open, child: const Text('فتح وردية'))
        else if (shift != null) FilledButton(onPressed: _close, child: const Text('قفل الوردية')),
        if (shift != null && widget.api.can('shifts_all')) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
          OutlinedButton.icon(key: const Key('drawerIn'), onPressed: () => _move('IN'), icon: const Icon(Icons.add), label: const Text('إيداع في الدرج')),
          OutlinedButton.icon(key: const Key('drawerOut'), onPressed: () => _move('OUT'), icon: const Icon(Icons.remove), label: const Text('سحب من الدرج')),
          OutlinedButton.icon(key: const Key('drawerOpen'), onPressed: _openDrawer, icon: const Icon(Icons.point_of_sale_outlined), label: const Text('فتح الدرج')),
        ])),
        for (final mv in moves)
          Padding(padding: const EdgeInsets.only(top: 4), child: Text('${mv['kind'] == 'IN' ? 'إيداع' : 'سحب'} ${fmtMoney(mv['amountPiasters'] as int)} - ${mv['reason']}', style: const TextStyle(fontSize: 13))),
        if (result != null) Padding(padding: const EdgeInsets.all(16), child: Text(result!, key: const Key('shiftResult'))),
        for (final o in others)
          Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton(
            key: Key('closeOther-${o['id']}'),
            onPressed: () async {
              final t = await ask(context, 'قفل وردية ${o['user']?['fullName'] ?? ''}', label: 'الفلوس اللي عديتها في درجه');
              final v = parseMoney(t ?? '');
              if (v == null) { if (t != null && mounted) toast(context, 'المبلغ غير صحيح. اكتب أرقام فقط.', error: true); return; }
              final r = await guard(context, () => widget.api.post('/shifts/${o['id']}/close', {'countedPiasters': v}));
              if (r != null) result = shiftResultText(r as Map<String, dynamic>, v);
              _load();
            },
            child: Text('قفل وردية ${o['user']?['fullName'] ?? ''} (مفتوحة)'),
          )),
      ])),
    );
  }
}
