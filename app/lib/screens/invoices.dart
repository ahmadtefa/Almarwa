import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import '../print_actions.dart';
import '../receipts.dart';
import 'ui.dart';

/// Sales invoice search: by number, item, customer, date range, amount. Detail + void + reprint.
class InvoicesScreen extends StatefulWidget {
  const InvoicesScreen({super.key, required this.api});
  final Api api;
  @override
  State<InvoicesScreen> createState() => _InvoicesScreenState();
}

class _InvoicesScreenState extends State<InvoicesScreen> {
  List<dynamic> list = [], customers = [], items = [];
  ShopInfo shop = ShopInfo();
  final qNumber = TextEditingController(), qAmount = TextEditingController(), qFrom = TextEditingController(), qTo = TextEditingController();
  int? qCustomer, qItem;
  bool busy = false;

  @override
  void initState() { super.initState(); _load(); _meta(); }
  Future<void> _meta() async {
    // The customer filter is optional: a user who may see invoices but may not
    // sell (a reports-only accountant) must still get the screen, not a refusal.
    List<dynamic>? c;
    try { c = await widget.api.get('/parties?kind=CUSTOMER') as List; } catch (_) { /* no customer filter */ }
    final i = await guard(context, () => widget.api.get('/items?limit=1000'));
    if (mounted) setState(() { customers = c ?? []; items = (i as List?) ?? []; });
    widget.api.get('/settings').then((s) { if (mounted && s is Map) shop = ShopInfo.fromSettings(s as Map<String, dynamic>); }).catchError((_) {});
  }

  Future<void> _load() async {
    setState(() => busy = true);
    final q = <String>[];
    if (qNumber.text.trim().isNotEmpty) q.add('number=${Uri.encodeComponent(qNumber.text.trim())}');
    if (qCustomer != null) q.add('customerId=$qCustomer');
    if (qItem != null) q.add('itemId=$qItem');
    if (qFrom.text.trim().isNotEmpty) q.add('from=${qFrom.text.trim()}');
    if (qTo.text.trim().isNotEmpty) q.add('to=${qTo.text.trim()}');
    if (qAmount.text.trim().isNotEmpty) {
      final a = parseMoney(qAmount.text);
      if (a == null) { toast(context, 'المبلغ غير صحيح. اكتب أرقام فقط مثل 250 أو 250.50.', error: true); setState(() => busy = false); return; }
      q.add('amountPiasters=$a');
    }
    final r = await guard(context, () => widget.api.get('/sales${q.isEmpty ? '' : '?${q.join('&')}'}'));
    if (mounted) setState(() { list = (r as List?) ?? []; busy = false; });
  }

  Future<String?> _date() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: now, firstDate: DateTime(2020), lastDate: now.add(const Duration(days: 1)));
    if (d == null) return null;
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  String _status(String s) => switch (s) { 'VOID' => 'ملغاة', 'RETURNED' => 'مرتجعة كلها', 'PARTIALLY_RETURNED' => 'مرتجعة جزء', _ => '' };

  /// The list stays light: when and how it was paid. A customer name only appears when the sale is on
  /// his account (the server stores one only then); a plain till sale reads «نقدي».
  String _saleSubtitle(dynamic s) {
    final who = s['customer'] != null ? '${s['customer']['name']}' : 'نقدي';
    return '${fmtWhen(s['at'])}  -  $who';
  }

  @override
  Widget build(BuildContext context) {
    return Padding(padding: const EdgeInsets.all(12), child: Column(children: [
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SizedBox(width: 130, child: TextField(key: const Key('qNumber'), controller: qNumber, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'رقم الفاتورة'), onSubmitted: (_) => _load())),
        SizedBox(width: 160, child: DropdownButtonFormField<int?>(
          key: const Key('qCustomer'), initialValue: qCustomer, decoration: const InputDecoration(labelText: 'العميل'),
          items: [const DropdownMenuItem<int?>(value: null, child: Text('الكل')), for (final c in customers) DropdownMenuItem<int?>(value: c['id'] as int, child: Text(c['name']))],
          onChanged: (v) { setState(() => qCustomer = v); _load(); },
        )),
        SizedBox(width: 160, child: DropdownButtonFormField<int?>(
          key: const Key('qItem'), initialValue: qItem, decoration: const InputDecoration(labelText: 'الصنف'),
          items: [const DropdownMenuItem<int?>(value: null, child: Text('الكل')), for (final i in items) DropdownMenuItem<int?>(value: i['id'] as int, child: Text(i['name'], overflow: TextOverflow.ellipsis))],
          onChanged: (v) { setState(() => qItem = v); _load(); },
        )),
        SizedBox(width: 110, child: TextField(key: const Key('qAmount'), controller: qAmount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'المبلغ بالجنيه'), onSubmitted: (_) => _load())),
        OutlinedButton.icon(onPressed: () async { final d = await _date(); if (d != null) { qFrom.text = d; _load(); } }, icon: const Icon(Icons.event), label: Text(qFrom.text.isEmpty ? 'من تاريخ' : qFrom.text)),
        OutlinedButton.icon(onPressed: () async { final d = await _date(); if (d != null) { qTo.text = d; _load(); } }, icon: const Icon(Icons.event), label: Text(qTo.text.isEmpty ? 'إلى تاريخ' : qTo.text)),
        if (qNumber.text.isNotEmpty || qAmount.text.isNotEmpty || qFrom.text.isNotEmpty || qTo.text.isNotEmpty || qCustomer != null || qItem != null)
          TextButton(onPressed: () { setState(() { qNumber.clear(); qAmount.clear(); qFrom.clear(); qTo.clear(); qCustomer = null; qItem = null; }); _load(); }, child: const Text('مسح البحث')),
      ]),
      const SizedBox(height: 8),
      Expanded(child: busy ? const Center(child: CircularProgressIndicator()) : list.isEmpty
          ? const Center(child: Text('مفيش فواتير مطابقة للبحث.', key: Key('emptyInvoices')))
          : ListView(children: [
              for (final s in list) ListTile(
                key: Key('sale-${s['number']}'),
                title: Text('${fmtInvNo(s['number'])}  -  ${fmtMoney(s['totalPiasters'])}'),
                subtitle: Text(_saleSubtitle(s)),
                trailing: ((s['creditPiasters'] as num?) ?? 0) > 0
                    ? Text('باقي ${fmtMoney(s['creditPiasters'])}', key: Key('saleDue-${s['number']}'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))
                    : ('${s['status']}' == 'VOID' || '${s['status']}'.contains('RETURN'))
                        ? Text(_status('${s['status']}'), style: const TextStyle(color: Colors.red))
                        : const Text('مدفوعة', style: TextStyle(color: Colors.green)),
                onTap: () => _open(s['number'] as int),
              ),
            ])),
    ]));
  }

  Future<void> _open(int number) async {
    final s = await guard(context, () => widget.api.get('/sales/$number'));
    if (s == null || !mounted) return;
    await showDialog(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: Text('فاتورة بيع ${fmtInvNo(number)}'),
      content: SizedBox(width: 520, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('التاريخ: ${fmtWhen(s['at'])}'),
        if (s['customer'] != null) Text('العميل: ${s['customer']['name']}'),
        Text('الإجمالي: ${fmtMoney(s['totalPiasters'])}  -  المدفوع: ${fmtMoney(s['paidPiasters'])}'),
        if ('${s['status']}' != 'POSTED') Text(_status('${s['status']}'), style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.red)),
        if (s['voidReason'] != null) Text('سبب الإلغاء: ${s['voidReason']}'),
        const Divider(),
        for (final l in (s['lines'] as List)) ListTile(dense: true,
          title: Text(l['item']['name']),
          subtitle: Text('${fmtQty(l['item']['unitType'] == 'WEIGHT', l['qty'])} × ${fmtMoney(l['unitPricePiasters'])}'
            '${l['listPricePiasters'] != null ? '  (بدل ${fmtMoney(l['listPricePiasters'])}${l['priceEditedBy'] != null ? ' - ${l['priceEditedBy']}' : ''})' : ''}'),
          trailing: Text(fmtMoney(lineAmount(l['item']['unitType'] == 'WEIGHT', l['unitPricePiasters'], l['qty']) - ((l['lineDiscountPiasters'] as num?)?.toInt() ?? 0)))),
      ])),
      actions: [
        OutlinedButton(key: const Key('invoiceReprint'), onPressed: () => _reprint(ctx, number), child: const Text('طباعة')),
        if ('${s['status']}' == 'POSTED' && widget.api.can('void_inv'))
          OutlinedButton(key: const Key('invoiceVoid'), onPressed: () { Navigator.pop(ctx); _void(number); }, child: const Text('إلغاء الفاتورة')),
        FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('تم')),
      ],
    ));
  }

  Future<void> _reprint(BuildContext ctx, int number) async {
    final s = await guard(ctx, () => widget.api.get('/sales/\$number'));
    if (s == null) return;
    try {
      await printReceipt(receiptFromSale(s as Map<String, dynamic>, shop, reprint: true), silent: false);
    } catch (_) {
      if (ctx.mounted) toast(ctx, 'تعذرت الطباعة. تأكد من الطابعة وجرّب تاني.', error: true);
    }
  }

  Future<void> _void(int number) async {
    final reason = await ask(context, 'إلغاء فاتورة بيع ${fmtInvNo(number)}', label: 'سبب الإلغاء (إجباري)');
    if (reason == null || !mounted) return;
    final r = await guard(context, () => widget.api.post('/sales/$number/void', {'reason': reason}));
    if (r != null) { toast(context, 'اتلغت الفاتورة ورجعت بضاعتها للمخزون.'); _load(); }
  }
}
