import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import 'ui.dart';
import 'package:flutter/services.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';

/// Reorder alerts: items that reached their minimum and still need ordering from the supplier.
/// An alert stays until a purchase invoice covers the item or someone dismisses it with a reason.
class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key, required this.api});
  final Api api;
  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  List<dynamic> open = [], history = [];
  /// Tier crossings: a customer number that reached a new tier. Shown above the stock alerts.
  List<dynamic> loyaltyEvents = [];
  bool busy = true, showHistory = false;

  @override
  void initState() { super.initState(); _load(); widget.api.dataVersion.addListener(_reload); }
  void _reload() { if (mounted) _load(); }
  @override
  void dispose() { widget.api.dataVersion.removeListener(_reload); super.dispose(); }

  Future<void> _load() async {
    final r = await guard(context, () => widget.api.get('/alerts'));
    final hst = await guard(context, () => widget.api.get('/alerts/history'));
    List<dynamic> tiers = [];
    try { final e = await widget.api.get('/loyalty/events'); if (e is List) tiers = e; } on ApiError { /* no loyalty permission */ }
    if (mounted) setState(() { open = ((r as Map?)?['rows'] as List?) ?? []; history = (hst as List?) ?? []; loyaltyEvents = tiers; busy = false; });
  }

  Future<void> _dismiss(Map<String, dynamic> a) async {
    final reason = await ask(context, 'إخفاء تنبيه «${a['item']['name']}»', label: 'السبب (إجباري) - مثال: الصنف اتوقف');
    if (reason == null || !mounted) return;
    final r = await guard(context, () => widget.api.post('/alerts/${a['id']}/dismiss', {'reason': reason}));
    if (r != null) { toast(context, 'اتخفى التنبيه وسُجل السبب.'); _load(); }
  }

  @override
  Widget build(BuildContext context) {
    if (busy) return const Center(child: CircularProgressIndicator());
    return Padding(padding: const EdgeInsets.all(12), child: Column(children: [
      Row(children: [
        Expanded(child: Text('أصناف وصلت لحد الطلب ومحتاجة تتطلب من المورد', style: Theme.of(context).textTheme.titleMedium)),
        TextButton.icon(key: const Key('alertsHistoryBtn'), onPressed: () => setState(() => showHistory = !showHistory),
          icon: const Icon(Icons.history), label: Text(showHistory ? 'التنبيهات المفتوحة' : 'المقفولة')),
      ]),
      if (loyaltyEvents.isNotEmpty) ...[
        const SizedBox(height: 4),
        Card(
          key: const Key('loyaltyAlerts'),
          color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.5),
          child: Padding(padding: const EdgeInsets.all(10), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('عملاء وصلوا لشريحة جديدة (${loyaltyEvents.length})', style: const TextStyle(fontWeight: FontWeight.bold)),
            for (final e in loyaltyEvents) ListTile(
              key: Key('loyaltyEvent-${e['id']}'),
              dense: true, contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.workspace_premium_outlined),
              title: Text('${e['name'] ?? e['phone']}  -  شريحة «${e['tierName']}»'),
              subtitle: Text('إجمالي مشترياته ${fmtMoney(e['totalPiasters'])}  -  ${fmtWhen(e['at'])}'),
              trailing: TextButton(key: Key('seen-${e['id']}'), onPressed: () async {
                await guard(context, () => widget.api.post('/loyalty/events/${e['id']}/seen', {}));
                _load();
              }, child: const Text('تم')),
            ),
          ])),
        ),
        const SizedBox(height: 4),
      ],
      const SizedBox(height: 8),
      Expanded(child: showHistory ? _historyView() : _openView()),
    ]));
  }

  /// Items for one supplier as plain text, ready to paste into WhatsApp.
  String orderText(String supplier, List<dynamic> rows) =>
      'طلب بضاعة من $supplier:\n${[for (final a in rows) '- ${a['item']['name']}: ${fmtQty(a['item']['unitType'] == 'WEIGHT', a['suggestedQty'])}${a['item']['unitType'] == 'WEIGHT' ? ' كجم' : ''}'].join('\n')}';

  Future<void> _copyOrder(String supplier, List<dynamic> rows) async {
    await Clipboard.setData(ClipboardData(text: orderText(supplier, rows)));
    if (mounted) toast(context, 'اتنسخ الطلب. الصقه في واتساب أو أي رسالة.');
  }

  Future<void> _printOrder(String supplier, List<dynamic> rows) async {
    try {
      final shop = await widget.api.get('/settings');
      final now = DateTime.now();
      await printSheet('order-list', () => buildOrderListPdf(shop: '${(shop as Map)['shopName']}', supplier: supplier, date: '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}',
        rows: [for (final a in rows) ['${a['item']['name']}', '${fmtQty(a['item']['unitType'] == 'WEIGHT', a['suggestedQty'])}${a['item']['unitType'] == 'WEIGHT' ? ' كجم' : ''}']]));
    } catch (_) {
      if (mounted) toast(context, 'تعذرت الطباعة. تأكد من الطابعة وجرّب تاني.', error: true);
    }
  }

  Widget _openView() {
    if (open.isEmpty) return const Center(child: Text('مفيش أصناف محتاجة تتطلب دلوقتي.', key: Key('emptyAlerts')));
    // grouped by the usual supplier: one list per supplier to copy or print
    final groups = <String, List<dynamic>>{};
    for (final a in open) { groups.putIfAbsent('${a['supplierName'] ?? 'من غير مورد'}', () => []).add(a); }
    return ListView(children: [
      for (final g in groups.entries) ...[
        Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [
          Expanded(child: Text('${g.key} (${g.value.length})', key: Key('group-${g.key}'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
          TextButton.icon(key: Key('copyOrder-${g.key}'), onPressed: () => _copyOrder(g.key, g.value), icon: const Icon(Icons.copy, size: 18), label: const Text('انسخ الطلب')),
          TextButton.icon(key: Key('printOrder-${g.key}'), onPressed: () => _printOrder(g.key, g.value), icon: const Icon(Icons.print_outlined, size: 18), label: const Text('اطبع')),
        ])),
        for (final a in g.value) _alertCard(a),
      ],
    ]);
  }

  Widget _alertCard(dynamic a) {
    return Column(children: [
      Card(child: ListTile(
        key: Key('alert-${a['id']}'),
        leading: const Icon(Icons.notification_important, color: Colors.red),
        title: Text(a['item']['name']),
        subtitle: Text('الرصيد: ${fmtQty(a['item']['unitType'] == 'WEIGHT', a['stock'])}  -  حد الطلب: ${fmtQty(a['item']['unitType'] == 'WEIGHT', a['minStock'])}'
          '${a['supplierName'] != null ? '  -  المورد: ${a['supplierName']}' : ''}'
          '\nالكمية المقترحة: ${fmtQty(a['item']['unitType'] == 'WEIGHT', a['suggestedQty'])}${a['item']['shelf'] != null ? '  -  ${a['item']['shelf']}' : ''}'),
        isThreeLine: true,
        trailing: TextButton(key: Key('dismiss-${a['id']}'), onPressed: () => _dismiss(a), child: const Text('إخفاء بسبب')),
      )),
    ]);
  }

  Widget _historyView() {
    if (history.isEmpty) return const Center(child: Text('مفيش تنبيهات اتقفلت لسه.', key: Key('emptyHistory')));
    return ListView(children: [
      for (final h in history) ListTile(
        key: Key('hist-${h['id']}'),
        dense: true,
        leading: Icon('${h['how']}' == 'PURCHASE' ? Icons.shopping_cart_outlined : Icons.visibility_off_outlined),
        title: Text(h['item']),
        subtitle: Text('${h['how']}' == 'PURCHASE'
            ? 'اتطلب بفاتورة شراء ${h['purchaseNumber'] != null ? fmtInvNo(h['purchaseNumber']) : ''}  -  ${h['resolvedAt'].toString().substring(0, 10)}'
            : 'اتخفى بواسطة ${h['dismissedBy'] ?? '-'}  -  ${h['resolvedAt'].toString().substring(0, 10)}\nالسبب: ${h['dismissReason'] ?? '-'}'),
      ),
    ]);
  }
}
