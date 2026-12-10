import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import 'table.dart';
import 'ui.dart';

/// One store the till can look at: its name, and what it holds. The first is always the till's own.
class StoreView {
  const StoreView({required this.id, required this.name, required this.code, required this.own, required this.rows});
  final String id, name, code;
  /// The store this till sells from. Every other store is for looking at.
  final bool own;
  final List<StoreRow> rows;
}

class StoreRow {
  const StoreRow(this.code, this.name, this.quantity);
  final String code, name, quantity;
}

String _qty(num q) => q == q.roundToDouble() ? '${q.toInt()}' : q.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');

/// «المخازن»: a tab for each store, one at a time.
///
/// The first tab is the till's own store, the one it sells from and the cashier works on. When the owner has ticked
/// «يشوف مخازن المروه» for this user, and the office allowed it too, a tab for each of the company's other stores
/// follows, with its balances, for looking only. Nothing on this screen sells from a store, picks one for a sale or
/// moves stock between them.
class StoresScreen extends StatefulWidget {
  const StoresScreen({super.key, required this.api});
  final Api api;
  @override
  State<StoresScreen> createState() => _StoresScreenState();
}

class _StoresScreenState extends State<StoresScreen> {
  List<StoreView> stores = const [];
  bool loading = true;
  /// The user may look (our permission) but the office has not allowed it for this device's account.
  bool officeSaysNo = false;

  @override
  void initState() { super.initState(); _load(); widget.api.dataVersion.addListener(_reload); }
  void _reload() { if (mounted) _load(); }
  @override
  void dispose() { widget.api.dataVersion.removeListener(_reload); super.dispose(); }

  Future<void> _load() async {
    final own = await guard(context, () => widget.api.get('/kayan/own-store'));
    final items = await guard(context, () => widget.api.get('/items?limit=1000'));
    final list = <StoreView>[];
    var no = false;
    if (own is Map) {
      list.add(StoreView(
        id: '${own['id']}', name: '${own['name']}', code: '${own['code'] ?? ''}', own: true,
        rows: [
          for (final i in (items as List? ?? const []))
            if (i is Map) StoreRow('${i['barcode'] ?? ''}', '${i['name'] ?? ''}', fmtQty(i['unitType'] == 'WEIGHT', (i['stock'] as num?)?.toInt() ?? 0)),
        ],
      ));
    }
    if (widget.api.can('company_stores')) {
      final other = await guard(context, () => widget.api.get('/kayan/company-stores'));
      if (other is Map) {
        if (other['can'] != true) {
          no = true;
        } else {
          for (final s in (other['stores'] as List? ?? const [])) {
            if (s is! Map) continue;
            list.add(StoreView(
              id: '${s['id']}', name: '${s['name']}', code: '${s['code'] ?? ''}', own: false,
              rows: [for (final l in (s['lines'] as List? ?? const [])) if (l is Map) StoreRow('${l['code'] ?? ''}', '${l['name'] ?? ''}', _qty((l['quantity'] as num?) ?? 0))],
            ));
          }
        }
      }
    }
    if (!mounted) return;
    setState(() { stores = list; officeSaysNo = no; loading = false; });
  }

  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context);
    if (loading) return const Center(child: CircularProgressIndicator());
    if (stores.isEmpty) {
      return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('الجهاز مش مقترن بالمروه، فمفيش مخازن تتعرض. اطلب من صاحب المحل يقرن الجهاز من «الربط بالمروه».', key: Key('storesEmpty'), textAlign: TextAlign.center)));
    }
    return DefaultTabController(
      length: stores.length,
      child: Column(children: [
        if (officeSaysNo)
          Container(
            key: const Key('storesOfficeNo'), width: double.infinity, color: th.colorScheme.secondaryContainer,
            padding: const EdgeInsets.all(10),
            child: Text('عندك صلاحية تشوف مخازن المروه، بس المروه نفسه مسمحش للحساب ده يشوفها. اطلب من مدير المروه يفعّلها.', style: TextStyle(color: th.colorScheme.onSecondaryContainer)),
          ),
        Material(
          color: th.colorScheme.surface,
          child: TabBar(
            key: const Key('storeTabs'), isScrollable: true, tabAlignment: TabAlignment.start,
            tabs: [for (final s in stores) Tab(key: Key('storeTab-${s.id}'), text: s.own ? '${s.name} (مخزني)' : s.name)],
          ),
        ),
        Expanded(child: TabBarView(children: [for (final s in stores) _StoreTab(store: s)])),
      ]),
    );
  }
}

class _StoreTab extends StatelessWidget {
  const _StoreTab({required this.store});
  final StoreView store;
  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          store.own ? 'ده مخزن الجهاز. البيع بيتم منه، وأرصدته هي اللي بتتخصم مع كل فاتورة.' : 'للعرض بس. البيع من مخزن الجهاز، والتحويل والتعديل بيتعملوا في المروه.',
          key: Key('storeNote-${store.id}'), style: th.textTheme.bodyMedium?.copyWith(color: th.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Expanded(child: AlTable(
          cols: const [AlCol('الباركود / الكود', flex: 3), AlCol('الصنف', flex: 5), AlCol('الرصيد', flex: 2, align: TextAlign.end)],
          rows: [for (final r in store.rows) [
            Padding(padding: const EdgeInsetsDirectional.only(end: 10), child: Text(r.code, textDirection: TextDirection.ltr, textAlign: TextAlign.start)),
            Text(r.name),
            Text(r.quantity, textAlign: TextAlign.end, style: const TextStyle(fontWeight: FontWeight.w600)),
          ]],
          emptyText: 'المخزن ده مفيهوش أرصدة لسه.',
        )),
      ]),
    );
  }
}
