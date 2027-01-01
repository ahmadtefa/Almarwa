import 'dart:ui' show FontFeature;
import 'package:flutter/material.dart';
import '../api.dart';
import '../party_pick.dart';
import '../money.dart';
import '../print_actions.dart';
import '../receipts.dart';
import '../whatsapp_receipt.dart';
import 'parties.dart';
import 'ui.dart';
import 'table.dart';

/// Sales invoice search: by number, item, customer, date range, amount. Detail + void + reprint.
class InvoicesScreen extends StatefulWidget {
  const InvoicesScreen({super.key, required this.api});
  final Api api;
  /// The table sizes its columns to the window; the invoice's status is the leftmost
  /// column, so a page wider than the window would hide it.
  static const double minPageWidth = 760;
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

  List<Widget> _saleCells(dynamic s) {
    final st = '${s['status']}';
    final due = ((s['creditPiasters'] as num?) ?? 0).toInt();
    final Widget badge = st == 'VOID'
        ? StatusBadge(_status(st), Tone.mute, dense: true)
        : st.contains('RETURN')
            ? StatusBadge(_status(st), Tone.warn, dense: true)
            : due > 0
                ? StatusBadge('باقي ${fmtMoney(due)}', Tone.bad, dense: true, key: Key('saleDue-${s['number']}'))
                : const StatusBadge('مدفوعة', Tone.ok, dense: true);
    return [
      Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(fmtInvNo(s['number']), maxLines: 1, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
        Text(_saleSubtitle(s), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: mutedText(context))),
      ]),
      MoneyCell(fmtMoney(s['totalPiasters']), bold: true, tone: st == 'VOID' ? Tone.mute : null),
      Center(child: badge),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Padding(padding: const EdgeInsets.all(12), child: Column(children: [
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SizedBox(width: 130, child: TextField(key: const Key('qNumber'), controller: qNumber, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'رقم الفاتورة'), onSubmitted: (_) => _load())),
        SizedBox(width: 200, child: PartyPickField(key: const Key('qCustomer'), label: 'العميل', parties: customers, value: qCustomer,
          kind: 'CUSTOMER', api: widget.api, allLabel: 'الكل', onPick: (v) { setState(() => qCustomer = v); _load(); })),
        SizedBox(width: 160, child: DropdownButtonFormField<int?>(
          key: const Key('qItem'), initialValue: qItem, isExpanded: true, decoration: const InputDecoration(labelText: 'الصنف'),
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
          : Card(child: AlTable(
              cols: const [AlCol('الفاتورة', flex: 6), AlCol('الإجمالي', flex: 3, align: TextAlign.center), AlCol('الحالة', width: 104, align: TextAlign.center)],
              rowKeys: [for (final s in list) Key('sale-${s['number']}')],
              onTap: (i) => _open(list[i]['number'] as int),
              rows: [for (final s in list) _saleCells(s)],
              footer: [Text('الإجمالي (${list.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                Text(fmtMoney(list.where((s) => '${s['status']}' != 'VOID').fold<int>(0, (a, s) => a + ((s['totalPiasters'] as num?) ?? 0).toInt())), textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, fontFeatures: [FontFeature.tabularFigures()])),
                const SizedBox()],
            ))),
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
        // نفس الإيصال اللي بيتطبع، بس ملف PDF + محادثة واتساب العميل
        OutlinedButton.icon(key: const Key('invoiceWhatsapp'), icon: const Icon(Icons.chat, color: Colors.green),
          onPressed: () => sendReceiptOnWhatsApp(ctx, sale: s as Map<String, dynamic>, shop: shop,
            phone: (s['party'] as Map?)?['phone'] as String?), label: const Text('واتساب')),
        // كشف الحساب من الفاتورة نفسها: زرار بيظهر بس لما الفاتورة على عميل (فاتورة نقدية بلا اسم مالهاش كشف)
        if (s['partyId'] != null)
          OutlinedButton(key: const Key('invoiceStatement'), onPressed: () { Navigator.pop(ctx); _statementFor((s['partyId'] as num).toInt()); }, child: const Text('كشف حساب العميل')),
        if ('${s['status']}' == 'POSTED' && widget.api.can('void_inv'))
          OutlinedButton(key: const Key('invoiceVoid'), onPressed: () { Navigator.pop(ctx); _void(number); }, child: const Text('إلغاء الفاتورة')),
        FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('تم')),
      ],
    ));
  }

  /// كشف حساب العميل من الفاتورة: نفس شاشة العملاء، بتفتح على العميل ده على طول.
  void _statementFor(int partyId) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => Scaffold(
      appBar: AppBar(title: const Text('كشف حساب العميل')),
      body: PartiesScreen(api: widget.api, kind: 'CUSTOMER', openPartyId: partyId))));
  }

  Future<void> _reprint(BuildContext ctx, int number) async {
    final s = await guard(ctx, () => widget.api.get('/sales/$number'));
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
