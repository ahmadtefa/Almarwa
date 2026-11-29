import 'package:flutter/material.dart';
import '../api.dart';
import 'cashier.dart';
import 'items.dart';
import 'stock.dart';
import 'shift.dart';
import 'reports.dart';
import 'settings.dart';
import 'activation.dart';
import 'users.dart';
import '../theme.dart';

class Shell extends StatefulWidget {
  const Shell({super.key, required this.api, required this.onLogout, this.prefs});
  final Api api;
  final Prefs? prefs;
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
    final api = widget.api;
    final pages = <(String, IconData, Widget)>[
      ('البيع', Icons.point_of_sale, CashierScreen(api: api)),
      if (api.canManage) ('الأصناف', Icons.inventory_2, ItemsScreen(api: api)),
      if (api.canManage) ('المخزون', Icons.warehouse, StockScreen(api: api)),
      ('الوردية', Icons.access_time, ShiftScreen(api: api)),
      if (api.canManage) ('التقارير', Icons.bar_chart, ReportsScreen(api: api)),
      if (owner) ('المستخدمون', Icons.group, UsersScreen(api: api)),
      if (owner) ('الإعدادات', Icons.settings, SettingsScreen(api: api, prefs: widget.prefs)),
    ];
    if (i >= pages.length) i = 0;
    final pr = widget.prefs;
    const rail = Brand.navy;
    Widget railBtn(IconData ic, String tip, VoidCallback? f, {Key? key}) =>
        IconButton(key: key, tooltip: tip, color: Colors.white, disabledColor: Colors.white24, icon: Icon(ic, size: 20), onPressed: f);
    return Scaffold(
      body: Column(children: [
        if (lic != null && lic!['mode'] != 'licensed')
          Material(
            color: lic!['mode'] == 'expired' ? Colors.red.shade100 : Colors.amber.shade100,
            child: ListTile(
              dense: true,
              key: const Key('licBanner'),
              title: Text(lic!['mode'] == 'expired' ? 'الترخيص منتهي: البرنامج للعرض فقط.' : 'فترة تجربة: باقي ${lic!['daysLeft']} يوم.', style: const TextStyle(color: Colors.black87)),
              trailing: TextButton(onPressed: () => setState(() => showAct = true), child: const Text('تفعيل')),
            ),
          ),
        Expanded(child: Row(children: [
          Container(
            key: const Key('sideRail'),
            width: 220,
            color: rail,
            child: Column(children: [
              Container(
                color: Brand.navyDeep,
                padding: const EdgeInsets.all(14),
                child: Row(children: [
                  Image.asset('assets/branding/almarwa-emblem-dark.png', height: 34, errorBuilder: (_, __, ___) => const SizedBox(height: 34)),
                  const SizedBox(width: 10),
                  const Expanded(child: Text('المروه لايت', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16))),
                ]),
              ),
              Expanded(child: ListView(padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8), children: [
                for (var n = 0; n < pages.length; n++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Material(
                      color: n == i ? Brand.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      child: InkWell(
                        key: Key('nav-${pages[n].$1}'),
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => setState(() => i = n),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                          child: Row(children: [Icon(pages[n].$2, color: Colors.white, size: 20), const SizedBox(width: 10), Expanded(child: Text(pages[n].$1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)))]),
                        ),
                      ),
                    ),
                  ),
              ])),
              if (pr != null) ListenableBuilder(listenable: pr, builder: (_, __) => Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    railBtn(Icons.remove, 'تصغير الخط', stepScale(pr.scale, -1) == null ? null : pr.smaller, key: const Key('fontMinus')),
                    Text(scalePercent(pr.scale), key: const Key('fontPct'), style: const TextStyle(color: Colors.white, fontSize: 12)),
                    railBtn(Icons.add, 'تكبير الخط', stepScale(pr.scale, 1) == null ? null : pr.bigger, key: const Key('fontPlus')),
                    railBtn(pr.dark ? Icons.light_mode : Icons.dark_mode, pr.dark ? 'الوضع الفاتح' : 'الوضع الداكن', () => pr.setDark(!pr.dark), key: const Key('themeBtn')),
                  ])),
              const Divider(color: Colors.white24, height: 1),
              Material(color: Colors.transparent, child: ListTile(
                dense: true,
                key: const Key('logout'),
                leading: const Icon(Icons.logout, color: Colors.white, size: 20),
                title: Text('خروج (${api.name})', style: const TextStyle(color: Colors.white), overflow: TextOverflow.ellipsis),
                onTap: widget.onLogout,
              )),
            ]),
          ),
          Expanded(child: pages[i].$3),
      ])),
      ]),
    );
  }
}
