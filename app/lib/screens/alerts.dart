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
  String search = '';

  /// فلترة التنبيهات بالاسم أو الباركود أو الكود.
  List<dynamic> _match(List<dynamic> xs) {
    final t = search.trim();
    if (t.isEmpty) return xs;
    return xs.where((a) {
      final it = (a['item'] as Map?) ?? const {};
      final hay = '${it['name'] ?? ''} ${it['barcode'] ?? ''} ${it['code'] ?? ''}';
      return hay.contains(t);
    }).toList();
  }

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

  /// «مسح الكل»: كل التنبيهات المفتوحة تختفي، واللي يجي بعد كده بس هو اللي يظهر.
  /// اللي بيتشال هو التنبيه مش البيانات: الصنف رصيده زي ما هو والقسط لسه على العميل،
  /// والتنبيه بيرجع لو حالته اتغيّرت (الصنف اتعمّر ونقص تاني، أو قسط جديد اتأخر).
  Future<void> _clearAll() async {
    final r = await guard(context, () => widget.api.post('/alerts/clear', {}));
    if (r == null || !mounted) return;
    widget.api.dataVersion.value++; // القايمة والجرس في الشريط يقرأوا العدد الجديد
    if (mounted) toast(context, 'اتمسحت التنبيهات. الجديد بس هو اللي هيظهر.');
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
    // الأقساط المتأخرة بتيجي في نفس القايمة بنوعها، ومالهاش صنف: بتفصل لوحدها قبل تقسيم النواقص
    final installments = open.where((a) => '${a['kind']}' == 'INSTALLMENT').toList();
    final stock = open.where((a) => '${a['kind']}' != 'INSTALLMENT').toList();
    final shortages = _match(stock.where(_isOut).toList());
    final lows = _match(stock.where((a) => !_isOut(a)).toList());
    return Padding(padding: const EdgeInsets.all(12), child: Column(children: [
      Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('مركز التنبيهات', style: Theme.of(context).textTheme.titleMedium),
          Text('نواقص ${shortages.length}  -  وصلت حد الطلب ${lows.length}${installments.isNotEmpty ? '  -  أقساط متأخرة ${installments.length}' : ''}', key: const Key('alertsCounts'), style: Theme.of(context).textTheme.bodySmall),
        ])),
        // «مسح الكل»: بضغطة واحدة التنبيهات المفتوحة تختفي والجرس يرجع صفر
        TextButton.icon(key: const Key('alertsClearAll'), onPressed: open.isEmpty ? null : _clearAll,
          icon: const Icon(Icons.clear_all), label: const Text('مسح الكل')),
        TextButton.icon(key: const Key('alertsHistoryBtn'), onPressed: () => setState(() => showHistory = !showHistory),
          icon: const Icon(Icons.history), label: Text(showHistory ? 'التنبيهات المفتوحة' : 'المقفولة')),
      ]),
      const SizedBox(height: 6),
      TextField(
        key: const Key('alertsSearch'),
        decoration: const InputDecoration(labelText: 'بحث بالصنف أو الباركود', prefixIcon: Icon(Icons.search), isDense: true),
        onChanged: (v) => setState(() => search = v),
      ),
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
      if (installments.isNotEmpty) ...[
        const SizedBox(height: 4),
        Card(key: const Key('installmentAlerts'), color: Theme.of(context).colorScheme.errorContainer.withValues(alpha: 0.35),
          child: Padding(padding: const EdgeInsets.all(10), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('أقساط متأخرة (${installments.length})', style: const TextStyle(fontWeight: FontWeight.bold)),
            for (final a in installments) ListTile(
              key: Key('installment-${a['id']}'),
              dense: true, contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_busy_outlined),
              title: Text('${a['partyName'] ?? ''}  -  ${fmtMoney(((a['amountPiasters'] as num?) ?? 0).toInt())}'),
              subtitle: Text('قسط ${a['seq'] ?? ''}  -  كان مستحق ${'${a['dueAt']}'.substring(0, 10)}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                TextButton(key: Key('collectCash-${a['id']}'), onPressed: () => _collect(a, 'CASH'), child: const Text('كاش')),
                TextButton(key: Key('collectCard-${a['id']}'), onPressed: () => _collect(a, 'CARD'), child: const Text('كارت')),
              ]),
            ),
          ])),
        ),
        const SizedBox(height: 4),
      ],
      const SizedBox(height: 8),
      Expanded(child: showHistory ? _historyView() : _openView(shortages, lows)),
    ]));
  }

  /// تحصيل قسط متأخر من التنبيهات: دفعة عادية كاش (من الوردية المفتوحة) أو كارت (مش من الدرج).
  Future<void> _collect(dynamic a, String method) async {
    final r = await guard(context, () => widget.api.post('/installments/${a['id']}/pay', {'method': method, if (method == 'CASH') 'fromDrawer': true}));
    if (r == null) return;
    if (mounted) toast(context, method == 'CASH' ? 'اتحصل القسط كاش ودخل الدرج.' : 'اتحصل القسط كارت.');
    _load();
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

  /// A shortage is an item that ran out (stock zero or less); everything else here reached its reorder point.
  static bool _isOut(dynamic a) {
    final k = a['kind'];
    if (k != null) return '$k' == 'OUT';
    return ((a['stock'] as num?) ?? 0) <= 0;
  }

  Widget _sectionTitle(String text, int n, Key key, IconData icon, Color color) => Padding(
    padding: const EdgeInsets.only(top: 10, bottom: 4),
    child: Row(key: key, children: [
      Icon(icon, size: 18, color: color), const SizedBox(width: 6),
      Expanded(child: Text('$text ($n)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: color))),
    ]),
  );

  /// صنف خلص: مفيش منه حاجة على الرف. يتقفل بالاستلام (أو بالإخفاء لو الصنف اتوقف).
  Widget _shortageCard(dynamic a) => Card(child: ListTile(
    key: Key('out-${a['item']['id']}'),
    leading: const Icon(Icons.remove_shopping_cart_outlined, color: Colors.red),
    title: Text('${a['item']['name']}'),
    subtitle: Text('خلص من المخزون (الرصيد ${fmtQty(a['item']['unitType'] == 'WEIGHT', a['stock'])})'
      '${a['supplierName'] != null ? '  -  المورد: ${a['supplierName']}' : ''}'
      '\nاطلب: ${fmtQty(a['item']['unitType'] == 'WEIGHT', a['suggestedQty'])}${a['item']['unitType'] == 'WEIGHT' ? ' كجم' : ''}${a['item']['shelf'] != null ? '  -  ${a['item']['shelf']}' : ''}'),
    isThreeLine: true,
    trailing: a['id'] != null ? TextButton(key: Key('dismiss-${a['id']}'), onPressed: () => _dismiss(a), child: const Text('إخفاء بسبب')) : null,
  ));

  Widget _openView(List<dynamic> shortages, List<dynamic> lows) {
    if (open.isEmpty) return const Center(child: Text('مفيش تنبيهات دلوقتي.', key: Key('emptyAlerts')));
    // grouped by the usual supplier: one list per supplier to copy or print
    final groups = <String, List<dynamic>>{};
    for (final a in lows) { groups.putIfAbsent('${a['supplierName'] ?? 'من غير مورد'}', () => []).add(a); }
    return ListView(children: [
      if (shortages.isNotEmpty) ...[
        _sectionTitle('نواقص: أصناف خلصت من المخزون', shortages.length, const Key('section-out'), Icons.remove_shopping_cart_outlined, Colors.red),
        for (final a in shortages) _shortageCard(a),
      ],
      if (lows.isNotEmpty)
        _sectionTitle('وصلت حد الطلب', lows.length, const Key('section-low'), Icons.trending_down, Colors.orange),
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
