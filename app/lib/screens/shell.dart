import 'package:flutter/material.dart';
import '../api.dart';
import 'cashier.dart';
import 'items.dart';
import 'stock.dart';
import 'shift.dart';
import 'reports.dart';
import 'settings.dart';

class Shell extends StatefulWidget {
  const Shell({super.key, required this.api, required this.onLogout});
  final Api api;
  final VoidCallback onLogout;
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int i = 0;
  @override
  Widget build(BuildContext context) {
    final owner = widget.api.role == 'OWNER';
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
      body: Row(children: [
        NavigationRail(
          selectedIndex: i,
          onDestinationSelected: (v) => setState(() => i = v),
          labelType: NavigationRailLabelType.all,
          destinations: [for (final p in pages) NavigationRailDestination(icon: Icon(p.$2), label: Text(p.$1))],
        ),
        const VerticalDivider(width: 1),
        Expanded(child: pages[i].$3),
      ]),
    );
  }
}
