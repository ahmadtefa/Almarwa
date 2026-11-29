import 'package:flutter/material.dart';
import '../api.dart';
import 'cashier.dart';
import 'items.dart';
import 'stock.dart';
import 'shift.dart';
import 'reports.dart';
import 'settings.dart';
import 'activation.dart';

class Shell extends StatefulWidget {
  const Shell({super.key, required this.api, required this.onLogout});
  final Api api;
  final VoidCallback onLogout;
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int i = 0;
  Map<String, dynamic>? lic;
  bool showAct = false, skipped = false;

  @override
  void initState() {
    super.initState();
    _lic(first: true);
  }

  Future<void> _lic({bool first = false}) async {
    try {
      final l = await widget.api.get('/license');
      if (!mounted) return;
      setState(() {
        lic = l as Map<String, dynamic>;
        // expired: go straight to activation; trial: only a banner (and a prompt in the last 5 days)
        if (first && lic!['mode'] == 'expired') showAct = true;
      });
    } catch (_) {}
  }
  @override
  Widget build(BuildContext context) {
    final owner = widget.api.role == 'OWNER';
    if (showAct && lic != null) {
      return ActivationScreen(
        api: widget.api, status: lic!,
        onActivated: () { setState(() => showAct = false); _lic(); },
        onSkip: lic!['mode'] == 'expired' ? null : () => setState(() => showAct = false));
    }
    final pages = <(String, IconData, Widget)>[
      ('الكاشير', Icons.point_of_sale, CashierScreen(api: widget.api)),
      ('الوردية', Icons.access_time, ShiftScreen(api: widget.api)),
      ('الأصناف', Icons.inventory_2, ItemsScreen(api: widget.api)),
      ('المخزن', Icons.warehouse, StockScreen(api: widget.api)),
      if (owner) ('التقارير', Icons.bar_chart, ReportsScreen(api: widget.api)),
      if (owner) ('الإعدادات', Icons.settings, SettingsScreen(api: widget.api)),
    ];
    if (i >= pages.length) i = 0;
    return Scaffold(
      appBar: AppBar(title: Text('المروه لايت - ${widget.api.name}'), actions: [
        TextButton(onPressed: widget.onLogout, child: const Text('خروج')),
      ]),
      body: Column(children: [
        if (lic != null && lic!['mode'] != 'licensed')
          Material(
            color: lic!['mode'] == 'expired' ? Colors.red.shade100 : Colors.amber.shade100,
            child: ListTile(
              dense: true,
              key: const Key('licBanner'),
              title: Text(lic!['mode'] == 'expired' ? 'الترخيص منتهي: البرنامج للعرض فقط.' : 'فترة تجربة: باقي ${lic!['daysLeft']} يوم.'),
              trailing: TextButton(onPressed: () => setState(() => showAct = true), child: const Text('تفعيل')),
            ),
          ),
        Expanded(child: Row(children: [
        NavigationRail(
          selectedIndex: i,
          onDestinationSelected: (v) => setState(() => i = v),
          labelType: NavigationRailLabelType.all,
          destinations: [for (final p in pages) NavigationRailDestination(icon: Icon(p.$2), label: Text(p.$1))],
        ),
        const VerticalDivider(width: 1),
        Expanded(child: pages[i].$3),
      ])),
      ]),
    );
  }
}
