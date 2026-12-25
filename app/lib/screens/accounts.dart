import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import '../theme.dart';
import 'ui.dart';
import 'table.dart';

/// الخزنة والبنك: قايمة حسابات (أكتر من خزنة وأكتر من حساب بنكي)، لكل واحد رصيده وكشفه،
/// وحركة بإيد بسبب مكتوب، وتحويل بين أي حسابين. الرصيد ماينزلش تحت الصفر — السيرفر هو اللي بيحكم.
class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key, required this.api, this.linked = false});
  final Api api;
  /// متقترن بالمروه: الحسابات هناك، والشاشة بتقول كده بدل ما تعمل حساب موازي هنا.
  final bool linked;
  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  List<dynamic> accounts = [];
  Map<String, dynamic>? st; // كشف الحساب المفتوح
  bool busy = true;
  int? openId;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    if (widget.linked) { if (mounted) setState(() => busy = false); return; }
    final r = await guard(context, () => widget.api.get('/accounts'));
    if (!mounted) return;
    setState(() {
      if (r is Map && r['accounts'] is List) accounts = r['accounts'] as List;
      busy = false;
    });
    if (openId != null) await _open(openId!);
  }

  Future<void> _open(int id) async {
    final r = await guard(context, () => widget.api.get('/accounts/$id/moves'));
    if (!mounted || r == null) return;
    setState(() { openId = id; st = r as Map<String, dynamic>; });
  }

  String _when(dynamic iso) {
    final d = DateTime.tryParse('${iso ?? ''}')?.toLocal();
    if (d == null) return '—';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }

  static const _refLabel = {'PURCHASE': 'فاتورة شراء', 'EXPENSE': 'مصروف', 'SHIFT_CLOSE': 'قفل وردية', 'MANUAL': 'حركة بإيد', 'TRANSFER': 'تحويل'};

  /// حركة بإيد: إيداع أو سحب، بسبب مكتوب.
  Future<void> _move(Map a, {required bool isIn}) async {
    final amount = TextEditingController(), reason = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(scrollable: true,
      title: Text('${isIn ? 'إيداع في' : 'سحب من'} «${a['name']}»'),
      content: SizedBox(width: 320, child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('الرصيد الحالي ${fmtMoney(a['balancePiasters'] ?? 0)}', style: TextStyle(fontSize: 12, color: mutedText(context))),
        const SizedBox(height: 8),
        TextField(key: const Key('accAmount'), controller: amount, autofocus: true, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'المبلغ', helperText: 'اكتب المبلغ بالجنيه، مثال: 250.50')),
        TextField(key: const Key('accReason'), controller: reason,
          decoration: const InputDecoration(labelText: 'السبب', helperText: 'مثلاً: رصيد افتتاحي، إيداع من الدرج، سداد مورد')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('accMoveOk'), onPressed: () => Navigator.pop(context, true), child: const Text('تسجيل')),
      ]));
    if (ok != true || !mounted) return;
    final p = parseMoney(amount.text);
    if (p == null || p <= 0) { toast(context, 'المبلغ غير صحيح. اكتب أرقام فقط مثل 250 أو 250.50.', error: true); return; }
    final r = await guard(context, () => widget.api.post('/accounts/${a['id']}/move',
      {'direction': isIn ? 'IN' : 'OUT', 'amountPiasters': p, 'reason': reason.text}));
    if (r == null || !mounted) return;
    toast(context, isIn ? 'اتسجل الإيداع في «${a['name']}».' : 'اتسجل السحب من «${a['name']}».');
    await _load();
    await _open(a['id'] as int);
  }

  /// تحويل بين أي حسابين: طرفين في مستند واحد.
  Future<void> _transfer(Map from) async {
    final others = accounts.where((x) => x['id'] != from['id']).toList();
    if (others.isEmpty) { toast(context, 'محتاج حسابين على الأقل للتحويل. ضيف حساب تاني الأول.', error: true); return; }
    int to = others.first['id'] as int;
    final amount = TextEditingController(), reason = TextEditingController();
    var date = DateTime.now();
    final ok = await showDialog<bool>(context: context, builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(scrollable: true,
      title: Text('تحويل من «${from['name']}»'),
      content: SizedBox(width: 340, child: Column(mainAxisSize: MainAxisSize.min, children: [
        DropdownButtonFormField<int>(key: const Key('accTo'), initialValue: to,
          decoration: const InputDecoration(labelText: 'إلى حساب'),
          items: [for (final o in others) DropdownMenuItem<int>(value: o['id'] as int, child: Text('${o['name']} (${o['typeName']})'))],
          onChanged: (v) => setD(() => to = v ?? to)),
        TextField(key: const Key('accAmount'), controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'المبلغ', helperText: 'التحويل مش مصروف ولا إيراد — الفلوس بتتنقل بين مكانين')),
        TextField(key: const Key('accReason'), controller: reason,
          decoration: const InputDecoration(labelText: 'السبب', helperText: 'مثلاً: توريد نقدية للبنك')),
        const SizedBox(height: 8),
        Row(children: [
          const Text('التاريخ: '), TextButton(key: const Key('accDate'),
            onPressed: () async {
              final d = await showDatePicker(context: ctx, initialDate: date, firstDate: DateTime(2020), lastDate: DateTime(2100));
              if (d != null) setD(() => date = d);
            }, child: Text('${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}')),
        ]),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('accTransferOk'), onPressed: () => Navigator.pop(context, true), child: const Text('حوّل')),
      ])));
    if (ok != true || !mounted) return;
    final p = parseMoney(amount.text);
    if (p == null || p <= 0) { toast(context, 'المبلغ غير صحيح. اكتب أرقام فقط مثل 250 أو 250.50.', error: true); return; }
    final r = await guard(context, () => widget.api.post('/accounts/transfer', {
      'fromAccountId': from['id'], 'toAccountId': to, 'amountPiasters': p, 'reason': reason.text,
      'date': '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
    }));
    if (r == null || !mounted) return;
    toast(context, 'اتحوّل ${fmtMoney(p)} من «${from['name']}».');
    await _load();
  }

  Future<void> _addAccount() async {
    final name = TextEditingController();
    var type = 'SAFE';
    final ok = await showDialog<bool>(context: context, builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
      title: const Text('حساب جديد'),
      content: SizedBox(width: 320, child: Column(mainAxisSize: MainAxisSize.min, children: [
        SegmentedButton<String>(key: const Key('accType'), segments: const [
          ButtonSegment(value: 'SAFE', label: Text('خزنة'), icon: Icon(Icons.savings_outlined)),
          ButtonSegment(value: 'BANK', label: Text('حساب بنكي'), icon: Icon(Icons.account_balance_outlined)),
        ], selected: {type}, onSelectionChanged: (v) => setD(() => type = v.first)),
        const SizedBox(height: 8),
        TextField(key: const Key('accName'), controller: name, autofocus: true,
          decoration: const InputDecoration(labelText: 'الاسم', helperText: 'مثلاً: الخزنة، خزنة الفرع، بنك مصر')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('accAddOk'), onPressed: () => Navigator.pop(context, true), child: const Text('إضافة')),
      ])));
    if (ok != true || !mounted) return;
    final r = await guard(context, () => widget.api.post('/accounts', {'type': type, 'name': name.text}));
    if (r == null || !mounted) return;
    await _load();
  }

  Future<void> _rename(Map a) async {
    final name = TextEditingController(text: '${a['name']}');
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: const Text('اسم الحساب'),
      content: TextField(key: const Key('accName'), controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'الاسم')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('accAddOk'), onPressed: () => Navigator.pop(context, true), child: const Text('حفظ')),
      ]));
    if (ok != true || !mounted) return;
    final r = await guard(context, () => widget.api.put('/accounts/${a['id']}', {'name': name.text}));
    if (r == null || !mounted) return;
    await _load();
  }

  Future<void> _delete(Map a) async {
    final r = await guard(context, () => widget.api.delete('/accounts/${a['id']}'));
    if (r == null || !mounted) return;
    toast(context, 'اتشال الحساب «${a['name']}».');
    if (openId == a['id']) setState(() { openId = null; st = null; });
    await _load();
  }

  Widget _card(Map a) {
    final balance = (a['balancePiasters'] as num?)?.toInt() ?? 0;
    return Card(
      key: Key('acc-${a['id']}'),
      child: Padding(padding: const EdgeInsets.all(10), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(a['type'] == 'BANK' ? Icons.account_balance_outlined : Icons.savings_outlined),
          const SizedBox(width: 8),
          Expanded(child: Text('${a['name']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          StatusBadge('${a['typeName']}', Tone.mute, dense: true),
          const SizedBox(width: 8),
          Text(fmtMoney(balance), key: Key('accBalance-${a['id']}'),
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: balance > 0 ? Brand.money : mutedText(context))),
        ]),
        const SizedBox(height: 4),
        Text('دخل ${fmtMoney(a['inPiasters'] ?? 0)}  ·  خرج ${fmtMoney(a['outPiasters'] ?? 0)}', style: TextStyle(fontSize: 12, color: mutedText(context))),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 4, children: [
          TextButton.icon(key: Key('accIn-${a['id']}'), onPressed: () => _move(a, isIn: true), icon: const Icon(Icons.add, size: 18), label: const Text('إيداع')),
          TextButton.icon(key: Key('accOut-${a['id']}'), onPressed: () => _move(a, isIn: false), icon: const Icon(Icons.remove, size: 18), label: const Text('سحب')),
          TextButton.icon(key: Key('accTransfer-${a['id']}'), onPressed: () => _transfer(a), icon: const Icon(Icons.swap_horiz, size: 18), label: const Text('تحويل')),
          TextButton.icon(key: Key('accStatement-${a['id']}'), onPressed: () => _open(a['id'] as int), icon: const Icon(Icons.receipt_long_outlined, size: 18), label: const Text('الكشف')),
          IconButton(tooltip: 'تغيير الاسم', key: Key('accRename-${a['id']}'), onPressed: () => _rename(a), icon: const Icon(Icons.edit_outlined, size: 18)),
          IconButton(tooltip: 'حذف الحساب', key: Key('accDelete-${a['id']}'), onPressed: () => _delete(a), icon: const Icon(Icons.delete_outline, size: 18)),
        ]),
      ])),
    );
  }

  Widget _statement(ColorScheme cs) {
    final s = st;
    if (s == null) return const SizedBox.shrink();
    final moves = ((s['moves'] as List?) ?? const []).cast<Map>();
    return Container(
      key: const Key('accStatement'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('كشف «${s['name']}»', style: const TextStyle(fontWeight: FontWeight.w800))),
          Text('دخل ${fmtMoney(s['inPiasters'] ?? 0)}  ·  خرج ${fmtMoney(s['outPiasters'] ?? 0)}  ·  الرصيد ${fmtMoney(s['balancePiasters'] ?? 0)}',
            style: TextStyle(fontSize: 12, color: mutedText(context))),
        ]),
        const SizedBox(height: 6),
        if (moves.isEmpty)
          Text('مفيش حركات على الحساب ده لسه.', key: const Key('accNoMoves'), style: TextStyle(color: mutedText(context)))
        else
          for (final m in moves) ListTile(
            key: Key('accMove-${m['id']}'),
            dense: true, contentPadding: EdgeInsets.zero,
            leading: Icon(m['kind'] == 'IN' ? Icons.south_west : Icons.north_east,
              color: m['kind'] == 'IN' ? Brand.ok : Brand.danger),
            title: Text('${m['reason'] ?? ''}'),
            subtitle: Text('${_when(m['at'])}  ·  ${_refLabel['${m['refType']}'] ?? 'حركة'}'),
            trailing: Text('${m['kind'] == 'IN' ? '+' : '−'}${fmtMoney(m['amountPiasters'] ?? 0)}',
              style: TextStyle(fontWeight: FontWeight.w800, color: m['kind'] == 'IN' ? Brand.ok : Brand.danger)),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (busy) return const Center(child: CircularProgressIndicator());
    return Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('الخزنة والبنك', style: Theme.of(context).textTheme.titleMedium),
          Text('مكان الفلوس ورصيد كل حساب وحركته. الدرج بتاع الوردية حاجة تانية، وبيتودع هنا عند القفل.',
            style: TextStyle(fontSize: 12, color: mutedText(context))),
        ])),
        if (!widget.linked) FilledButton.icon(key: const Key('accAdd'), onPressed: _addAccount,
          icon: const Icon(Icons.add), label: const Text('حساب جديد')),
      ]),
      const SizedBox(height: 8),
      if (widget.linked)
        // مقترن بالمروه: الفلوس هناك. مفيش حساب موازي هنا، عشان نفس الكاش مايتحسبش مرتين.
        Card(key: const Key('accLinked'), child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [const Icon(Icons.info_outline), const SizedBox(width: 8),
            Text('الحسابات في المروه', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))]),
          const SizedBox(height: 6),
          const Text('الجهاز ده متقترن بالمروه، فالخزائن والحسابات البنكية بتتسجل هناك — مفيش حساب تاني هنا عشان نفس الفلوس ما تتحسبش مرتين.'),
        ]))),
      if (!widget.linked) Expanded(child: ListView(children: [
        for (final a in accounts.whereType<Map>()) _card(a),
        if (accounts.isEmpty) const Padding(padding: EdgeInsets.all(24),
          child: Text('مفيش حسابات لسه. اضغط «حساب جديد» واعمل الخزنة أو حساب البنك.', key: Key('accEmpty'))),
        _statement(cs),
      ])),
    ]));
  }
}
