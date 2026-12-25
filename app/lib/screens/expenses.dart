import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import 'ui.dart';
import 'table.dart';

/// Simple expenses: pick a type, amount, optional note, tick if it came out of the drawer. Owner and manager.
class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key, required this.api});
  final Api api;
  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

String _d(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class _ExpensesScreenState extends State<ExpensesScreen> {
  List<dynamic> cats = [], rows = [], byCat = [], byMonth = [];
  int total = 0;
  late DateTime from, to;

  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    from = DateTime(n.year, n.month, 1);
    to = n;
    _load();
  }

  Future<void> _load() async {
    final c = await guard(context, () => widget.api.get('/expenses/categories'));
    final r = await guard(context, () => widget.api.get('/expenses?from=${_d(from)}&to=${_d(to)}'));
    if (!mounted) return;
    setState(() {
      if (c != null) cats = c as List;
      if (r != null) { rows = r['rows']; total = r['totalPiasters']; byCat = r['byCategory']; byMonth = r['byMonth']; }
    });
  }

  Future<void> _pick(bool isFrom) async {
    final d = await showDatePicker(context: context, initialDate: isFrom ? from : to, firstDate: DateTime(2020), lastDate: DateTime(2100));
    if (d == null) return;
    setState(() { if (isFrom) { from = d; } else { to = d; } });
    _load();
  }

  Future<void> _add() async {
    int? cat;
    final amount = TextEditingController(), note = TextEditingController();
    var drawer = false;
    int? payAccountId; // مصروف من خزنة أو بنك
    var payAccounts = <dynamic>[];
    try { final r = await widget.api.get('/accounts'); if (r is Map && r['accounts'] is List) payAccounts = r['accounts'] as List; } on ApiError { payAccounts = []; }
    var date = DateTime.now();
    final ok = await showDialog<bool>(context: context, builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(scrollable: true, 
      title: const Text('مصروف جديد'),
      content: SizedBox(width: 340, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        DropdownButtonFormField<int>(
          key: const Key('expCat'),
          initialValue: cat,
          decoration: const InputDecoration(labelText: 'النوع'),
          items: [for (final c in cats) DropdownMenuItem<int>(value: c['id'] as int, child: Text(c['name']))],
          onChanged: (v) => setD(() => cat = v),
        ),
        Align(alignment: AlignmentDirectional.centerStart, child: TextButton.icon(onPressed: () async {
          final n = await ask(ctx, 'نوع مصروف جديد', label: 'الاسم');
          if (n == null) return;
          final r = await guard(ctx, () => widget.api.post('/expenses/categories', {'name': n}));
          if (r != null) { await _load(); setD(() => cat = r['id'] as int); }
        }, icon: const Icon(Icons.add), label: const Text('نوع جديد'))),
        TextField(key: const Key('expAmount'), controller: amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'المبلغ')),
        TextField(controller: note, decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)')),
        ListTile(contentPadding: EdgeInsets.zero, title: Text('التاريخ: ${_d(date)}'), trailing: const Icon(Icons.calendar_today), onTap: () async {
          final d = await showDatePicker(context: ctx, initialDate: date, firstDate: DateTime(2020), lastDate: DateTime(2100));
          if (d != null) setD(() => date = d);
        }),
        CheckboxListTile(key: const Key('expDrawer'), contentPadding: EdgeInsets.zero, value: drawer, onChanged: (v) => setD(() => drawer = v ?? false),
            title: const Text('اتدفع من درج الكاش'), subtitle: const Text('بيتخصم من الفلوس المتوقعة في الدرج عند قفل الوردية')),
        if (payAccounts.isNotEmpty) DropdownButtonFormField<int?>(
          key: const Key('expAcc'),
          initialValue: payAccountId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'أو من خزنة / بنك'),
          items: [const DropdownMenuItem<int?>(value: null, child: Text('مش من حساب')),
            for (final a in payAccounts.whereType<Map>())
              DropdownMenuItem<int?>(value: a['id'] as int, child: Text('${a['name']} (${a['typeName']}) — ${fmtMoney(a['balancePiasters'] ?? 0)}'))],
          onChanged: (v) => setD(() { payAccountId = v; if (v != null) drawer = false; }),
        ),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('expSave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
      ],
    )));
    if (ok != true || !mounted) return;
    final p = parseMoney(amount.text);
    if (cat == null) { toast(context, 'اختار نوع المصروف.', error: true); return; }
    if (p == null || p <= 0) { toast(context, 'المبلغ غير صحيح. اكتب أرقام فقط مثل 250 أو 250.50.', error: true); return; }
    final r = await guard(context, () => widget.api.post('/expenses', {'categoryId': cat, 'amountPiasters': p, 'note': note.text, 'fromDrawer': drawer, 'date': _d(date),
      if (payAccountId != null) 'paidFromAccountId': payAccountId}));
    if (r != null) { toast(context, 'اتسجل المصروف.'); _load(); }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          FilledButton.icon(key: const Key('addExpense'), onPressed: _add, icon: const Icon(Icons.add), label: const Text('مصروف جديد')),
          OutlinedButton(onPressed: () => _pick(true), child: Text('من ${_d(from)}')),
          OutlinedButton(onPressed: () => _pick(false), child: Text('إلى ${_d(to)}')),
          Text('الإجمالي: ${fmtMoney(total)}', key: const Key('expTotal'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        ]),
        if (byCat.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text([for (final c in byCat) '${c['category']}: ${fmtMoney(c['totalPiasters'])}'].join('   |   '))),
        if (byMonth.length > 1) Text([for (final m in byMonth) '${m['month']}: ${fmtMoney(m['totalPiasters'])}'].join('   |   ')),
        const Divider(),
        Expanded(child: rows.isEmpty
            ? const Center(child: Text('مفيش مصروفات في الفترة دي.'))
            : Card(child: AlTable(
                cols: const [AlCol('المصروف', flex: 6), AlCol('المبلغ', flex: 3, align: TextAlign.center), AlCol('حذف', width: 56, align: TextAlign.center)],
                rows: [for (final e in rows) [
                  Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Flexible(child: Text('${e['category']['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
                      if (e['fromDrawer'] == true) ...[const SizedBox(width: 6), const StatusBadge('من الدرج', Tone.warn, dense: true)],
                    ]),
                    Text('${_d(DateTime.parse(e['at']).toLocal())}${(e['note'] ?? '') != '' ? '  -  ${e['note']}' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: mutedText(context))),
                  ]),
                  MoneyCell(fmtMoney(e['amountPiasters']), bold: true, tone: Tone.bad),
                  IconButton(tooltip: 'حذف', icon: const Icon(Icons.delete_outline), onPressed: () async {
                    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(scrollable: true,
                      title: const Text('حذف المصروف'), content: const Text('تحذف المصروف ده؟'),
                      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('لا')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('احذف'))]));
                    if (ok != true || !mounted) return;
                    final r = await guard(context, () => widget.api.delete('/expenses/${e['id']}'));
                    if (r != null) _load();
                  }),
                ]],
              ))),
      ]),
    );
  }
}
