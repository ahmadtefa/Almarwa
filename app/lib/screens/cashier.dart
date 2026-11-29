import 'package:flutter/material.dart';
import '../api.dart';
import '../cart.dart';
import '../money.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';
import 'ui.dart';

class CashierScreen extends StatefulWidget {
  const CashierScreen({super.key, required this.api});
  final Api api;
  @override
  State<CashierScreen> createState() => _CashierScreenState();
}

class _CashierScreenState extends State<CashierScreen> {
  Cart cart = Cart();
  final List<Cart> held = [];
  final scan = TextEditingController();
  final focus = FocusNode();
  List<dynamic> results = [];
  Map<String, dynamic> shop = {'shopName': '', 'receiptFooter': ''};

  @override
  void initState() {
    super.initState();
    widget.api.get('/settings').then((s) { if (mounted && s is Map<String, dynamic>) setState(() => shop = s); }).catchError((_) {});
  }

  /// Adds an item; weight items ask for the weight in kg first.
  Future<void> _addItem(Map<String, dynamic> i) async {
    final isW = i['unitType'] == 'WEIGHT';
    var qty = 1;
    if (isW) {
      final t = await ask(context, 'الوزن بالكيلو - ${i['name']}', label: 'مثال 0.250');
      if (t == null) return;
      final g = parseGrams(t);
      if (g == null) {
        if (mounted) toast(context, 'الوزن غير صحيح. اكتب رقم بالكيلو مثل 0.25 أو 1.5.', error: true);
        return;
      }
      qty = g;
    }
    setState(() => cart.add(i['id'], i['name'], i['pricePiasters'], isWeight: isW, qty: qty));
  }

  Future<void> _submit(String code) async {
    final q = code.trim();
    if (q.isEmpty) return;
    // barcode first (exact), then name search
    try {
      final i = await widget.api.get('/items/barcode/${Uri.encodeComponent(q)}');
      await _addItem(i);
      results = [];
    } on ApiError catch (e) {
      if (e.status != 404) {
        if (mounted) toast(context, e.message, error: true);
      } else {
        final r = await guard(context, () => widget.api.get('/items?q=${Uri.encodeComponent(q)}'));
        if (r != null) {
          setState(() => results = r as List);
          if (r.isEmpty && mounted) toast(context, 'مفيش صنف بالاسم أو الباركود ده. أضفه من شاشة الأصناف.', error: true);
        }
      }
    }
    scan.clear();
    focus.requestFocus();
  }

  Future<void> _pay() async {
    if (cart.isEmpty) return;
    final total = cart.total;
    final cashS = await ask(context, 'الإجمالي ${fmtMoney(total)} - المدفوع نقدًا', label: 'نقدي', initial: fmtMoney(total).replaceAll(',', ''));
    if (cashS == null) return;
    final cash = parseMoney(cashS);
    if (cash == null) { if (mounted) toast(context, 'المبلغ غير صحيح. اكتب أرقام فقط مثل 150 أو 150.50.', error: true); return; }
    int card = 0;
    if (cash < total) card = total - cash; // remainder by card
    final sale = await guard(context, () => widget.api.post('/sales', cart.toSaleJson(cash: cash, card: card)));
    if (sale == null) return;
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('فاتورة رقم ${sale['number']}'),
        content: Text('${shop['shopName']}\n${cart.describe()}\n\nالإجمالي: ${fmtMoney(sale['totalPiasters'])}\nنقدي: ${fmtMoney(sale['cashPiasters'])}  كارت: ${fmtMoney(sale['cardPiasters'])}\nالباقي للعميل: ${fmtMoney(sale['changePiasters'])}\n${shop['receiptFooter']}'),
        actions: [
          TextButton(
            key: const Key('printReceipt'),
            onPressed: () async {
              try {
                await printReceipt(ReceiptData(
                  shopName: '${shop['shopName']}', footer: '${shop['receiptFooter']}', number: sale['number'], at: DateTime.now(),
                  lines: [for (final l in cart.lines) ReceiptLine(l.name, fmtQty(l.isWeight, l.qty), l.pricePiasters, l.total)],
                  subtotal: sale['subtotalPiasters'], discount: sale['discountPiasters'], total: sale['totalPiasters'],
                  cash: sale['cashPiasters'], card: sale['cardPiasters'], change: sale['changePiasters']));
              } catch (_) {
                if (mounted) toast(context, 'تعذرت الطباعة. تأكد إن الطابعة متوصلة ومتعرفة على الجهاز وجرّب تاني.', error: true);
              }
            },
            child: const Text('طباعة الإيصال'),
          ),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('تمام')),
        ],
      ),
    );
    setState(() => cart = Cart());
    focus.requestFocus();
  }

  Future<void> _return() async {
    final n = await ask(context, 'مرتجع: رقم الفاتورة', label: 'رقم الفاتورة', number: true);
    final num = int.tryParse(n ?? '');
    if (num == null) return;
    final r = await guard(context, () => widget.api.post('/sales/$num/return'));
    if (r != null && mounted) toast(context, 'اترجعت الفاتورة $num. رجّع للعميل ${fmtMoney(r['refundPiasters'])}.');
  }

  Future<void> _discount() async {
    final s = await ask(context, 'خصم على الفاتورة', label: 'مبلغ الخصم');
    if (s == null) return;
    final d = parseMoney(s);
    if (d == null || d > cart.subtotal) { if (mounted) toast(context, 'الخصم غير صحيح. اكتب مبلغ من صفر لحد ${fmtMoney(cart.subtotal)}.', error: true); return; }
    setState(() => cart.discountPiasters = d);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          flex: 3,
          child: Column(children: [
            TextField(key: const Key('scan'), controller: scan, focusNode: focus, autofocus: true,
                decoration: const InputDecoration(labelText: 'امسح الباركود أو اكتب اسم الصنف واضغط Enter', prefixIcon: Icon(Icons.qr_code_scanner)), onSubmitted: _submit),
            Expanded(
              child: results.isNotEmpty
                  ? ListView(children: [
                      for (final i in results)
                        ListTile(title: Text(i['name']), subtitle: Text('رصيد ${i['stock']}'), trailing: Text(fmtMoney(i['pricePiasters'])),
                            onTap: () async { await _addItem(i as Map<String, dynamic>); setState(() => results = []); focus.requestFocus(); })
                    ])
                  : ListView(children: [
                      for (final l in cart.lines)
                        ListTile(
                          title: Text(l.name),
                          subtitle: Text('${fmtMoney(l.pricePiasters)}${l.isWeight ? ' / كجم' : ''} × ${fmtQty(l.isWeight, l.qty)}'),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            IconButton(icon: const Icon(Icons.remove), onPressed: () => setState(() => cart.setQty(l.itemId, l.qty - (l.isWeight ? 100 : 1)))),
                            Text(fmtQty(l.isWeight, l.qty)),
                            IconButton(icon: const Icon(Icons.add), onPressed: () => setState(() => cart.setQty(l.itemId, l.qty + (l.isWeight ? 100 : 1)))),
                            SizedBox(width: 80, child: Text(fmtMoney(l.total), textAlign: TextAlign.end)),
                          ]),
                        )
                    ]),
            ),
          ]),
        ),
        const SizedBox(width: 16),
        SizedBox(
          width: 260,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('الإجمالي', style: Theme.of(context).textTheme.titleMedium),
            Text(fmtMoney(cart.total), key: const Key('total'), style: Theme.of(context).textTheme.displaySmall),
            if (cart.discountPiasters > 0) Text('خصم ${fmtMoney(cart.discountPiasters)}'),
            const SizedBox(height: 12),
            FilledButton(key: const Key('payBtn'), onPressed: cart.isEmpty ? null : _pay, child: const Text('دفع')),
            OutlinedButton(onPressed: cart.isEmpty ? null : _discount, child: const Text('خصم')),
            OutlinedButton(onPressed: cart.isEmpty ? null : () => setState(() { held.add(cart); cart = Cart(); }), child: const Text('تعليق الفاتورة')),
            if (held.isNotEmpty)
              OutlinedButton(onPressed: cart.isEmpty ? () => setState(() => cart = held.removeLast()) : null, child: Text('استرجاع معلّقة (${held.length})')),
            OutlinedButton(onPressed: cart.isEmpty ? null : () => setState(cart.clear), child: const Text('مسح')),
            const Divider(),
            OutlinedButton(onPressed: _return, child: const Text('مرتجع بالرقم')),
          ]),
        ),
      ]),
    );
  }
}
