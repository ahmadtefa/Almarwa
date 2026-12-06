import 'package:flutter/material.dart';

import 'api.dart';
import 'kayan.dart';
import 'money.dart';

/// The office's catalogue and customers, as the last sync left them: a look,
/// never a change. The till sells Lite's own items; this window only answers
/// «هل الصنف ده موجود في المروه؟» and «إيه رقم العميل؟».
Future<void> showKayanDirectory(BuildContext context, Api api) => showDialog<void>(
      context: context,
      builder: (_) => _KayanDirectory(api: api),
    );

class _KayanDirectory extends StatefulWidget {
  const _KayanDirectory({required this.api});
  final Api api;
  @override
  State<_KayanDirectory> createState() => _KayanDirectoryState();
}

class _KayanDirectoryState extends State<_KayanDirectory> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  final _search = TextEditingController();
  List<KayanItem> _items = const [];
  List<KayanCustomer> _customers = const [];
  bool _loading = true;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = ''; });
    final q = _search.text;
    try {
      final items = await fetchKayanItems(widget.api, q: q);
      final customers = await fetchKayanCustomers(widget.api, q: q);
      if (!mounted) return;
      setState(() { _items = items; _customers = customers; _loading = false; });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = e is ApiError ? e.message : 'مش قادر أقرا دليل المروه دلوقتي.'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(children: [
        const Expanded(child: Text('دليل المروه (قراءة فقط)')),
        IconButton(key: const Key('kayanDirClose'), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
      ]),
      content: SizedBox(
        width: 560,
        height: 480,
        child: Column(children: [
          TextField(
            key: const Key('kayanDirSearch'),
            controller: _search,
            autofocus: true,
            onSubmitted: (_) => _load(),
            decoration: InputDecoration(
              hintText: 'اكتب اسم أو كود أو باركود أو تليفون',
              prefixIcon: const Icon(Icons.search),
              // A search that is cleared, not a second way to run it: Enter
              // searches, and «مسح» empties the box.
              suffixIcon: TextButton(
                key: const Key('kayanDirClear'),
                onPressed: () { _search.clear(); _load(); },
                child: const Text('مسح'),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TabBar(controller: _tabs, tabs: const [Tab(text: 'الأصناف'), Tab(text: 'العملاء')]),
          if (_error.isNotEmpty)
            Padding(padding: const EdgeInsets.all(12), child: Text(_error, key: const Key('kayanDirError'), style: TextStyle(color: Theme.of(context).colorScheme.error)))
          else if (_loading)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else
            Expanded(
              child: TabBarView(controller: _tabs, children: [
                _items.isEmpty
                    ? const Center(child: Text('مفيش أصناف مطابقة في نسخة المروه.'))
                    : ListView.separated(
                        key: const Key('kayanItems'),
                        itemCount: _items.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final it = _items[i];
                          final codes = [it.code, it.barcode].where((c) => (c ?? '').isNotEmpty).join(' · ');
                          return ListTile(
                            title: Text(it.name),
                            subtitle: Text(codes.isEmpty ? 'بدون كود' : codes),
                            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                              Text('${fmtMoney(it.pricePiasters)} ج.م', style: const TextStyle(fontWeight: FontWeight.w600)),
                              Text('المخزون ${it.stock}', style: const TextStyle(fontSize: 12)),
                            ]),
                          );
                        },
                      ),
                _customers.isEmpty
                    ? const Center(child: Text('مفيش عملاء مطابقين في نسخة المروه.'))
                    : ListView.separated(
                        key: const Key('kayanCustomers'),
                        itemCount: _customers.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final c = _customers[i];
                          final sub = [c.code, c.phone].where((x) => (x ?? '').isNotEmpty).join(' · ');
                          return ListTile(title: Text(c.name), subtitle: Text(sub.isEmpty ? 'بدون كود' : sub));
                        },
                      ),
              ]),
            ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('إغلاق'))],
    );
  }
}
