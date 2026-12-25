import '../brand_mark.dart';
import '../menu_prefs.dart';
import '../shop_brand.dart';
import '../scroll_area.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../images.dart';
import '../api.dart';
import 'cashier.dart';
import 'home.dart';
import 'items.dart';
import 'stock.dart';
import 'shift.dart';
import 'reports.dart';
import 'settings.dart';
import 'printing_screen.dart';
import 'audit.dart';
import 'activation.dart';
import 'users.dart';
import 'expenses.dart';
import 'parties.dart';
import 'purchases.dart';
import 'invoices.dart';
import 'alerts.dart';
import 'accounts.dart';
import '../theme.dart';
import '../kayan.dart';
import '../send_attempt.dart';
import '../license_banner.dart';
import 'kayan.dart' show KayanScreen, KayanStatusChip;
import 'stores.dart';
import 'ui.dart';

/// The minimum width a screen asks for. A screen that lays itself out for the window it is
/// given asks for little, so its leftmost column (the statement's numbers, the invoice's
/// status) stays on screen; every other screen keeps the 900 it was built around.
double pageMinWidth(Widget page) {
  if (page is PartiesScreen) return PartiesScreen.minPageWidth;
  if (page is InvoicesScreen) return InvoicesScreen.minPageWidth;
  return 900;
}

class Shell extends StatefulWidget {
  const Shell({super.key, required this.api, required this.onLogout, this.prefs});
  final Api api;
  final Prefs? prefs;
  final VoidCallback onLogout;
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  /// The short KAYAN state beside the header: read on a timer, silent until the till is paired.
  late final KayanPoller _kayan = KayanPoller(widget.api);
  int i = 0;
  Map<String, dynamic>? lic;
  Timer? _licTimer;
  bool showAct = false, skipped = false;
  int alertCount = 0;
  /// عناوين الصفحات في آخر بناء: بتخلي زرار «بيع جديد» في الصفحة الرئيسية يودّي على صفحة البيع
  List<String> pageTitles = [];

  bool _wasPaired = false;
  /// The stores tab appears the moment the till is paired, and goes when it is unpaired.
  void _kayanChanged() {
    final now = _kayan.state.configured;
    if (now != _wasPaired) { _wasPaired = now; if (mounted) setState(() {}); }
  }

  void goTo(String title) {
    final k = pageTitles.indexWhere((t) => t.startsWith(title));
    if (k >= 0 && mounted) setState(() => i = k);
  }
  bool activityReady = false;
  String? activityError;

  @override
  void initState() {
    super.initState();
    // the day count must not freeze while the app stays open all night
    _licTimer = Timer.periodic(const Duration(minutes: 30), (_) => _lic());
    WidgetsBinding.instance.addObserver(this);
    _kayan.start();
    _kayan.addListener(_kayanChanged);
    _loadActivities();
    widget.api.activityEpoch.addListener(_activityChanged);
    _lic(first: true);
    _loadPhoto();
    menuPrefs.addListener(_menuChanged);
    menuPrefs.load();
    _alertCount();
    widget.api.dataVersion.addListener(_alertCount);
  }

  void _menuChanged() { if (mounted) setState(() {}); }
  void _activityChanged() { if (mounted) { setState(() => i = 0); _alertCount(); } }

  /// The shop's activities must be known before any screen asks for data: every call names its activity.
  Future<void> _loadActivities() async {
    try {
      await widget.api.loadActivities();
      if (mounted) setState(() { activityReady = true; activityError = null; });
      _alertCount();
    } on ApiError catch (e) {
      if (mounted) setState(() => activityError = e.message);
    }
  }

  /// The one switcher. A shop with a single activity never sees it.
  Widget _switcher({required bool light}) {
    final color = light ? Colors.white : null;
    return PopupMenuButton<int>(
      key: const Key('activitySwitcher'),
      tooltip: 'تغيير النشاط',
      onSelected: api.switchActivity,
      itemBuilder: (_) => [for (final a in api.activities) CheckedPopupMenuItem<int>(key: Key('activity-${a['id']}'), value: a['id'] as int, checked: a['id'] == api.activityId, child: Text('${a['name']}'))],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.storefront_outlined, size: 18, color: color),
          const SizedBox(width: 6),
          Flexible(child: Text(api.activityName, key: const Key('activityName'), overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontWeight: FontWeight.w600))),
          Icon(Icons.arrow_drop_down, color: color),
        ]),
      ),
    );
  }
  /// The manager opens the connection screen; the till keeps selling behind it.
  Future<void> _openKayan() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => KayanScreen(api: widget.api)));
    if (mounted) _kayan.refresh();
  }

  @override
  /// The app comes back to the front: read the line and send what waited while it was away.
  @override
  void didChangeAppLifecycleState(AppLifecycleState st) {
    if (st == AppLifecycleState.resumed) { _kayan.refresh(); _kayan.catchUp(); }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _licTimer?.cancel(); _kayan.removeListener(_kayanChanged); _kayan.dispose(); widget.api.activityEpoch.removeListener(_activityChanged); menuPrefs.removeListener(_menuChanged); widget.api.dataVersion.removeListener(_alertCount); super.dispose(); }

  Future<void> _alertCount() async {
    if (!widget.api.can('purchase')) { if (mounted && alertCount != 0) setState(() => alertCount = 0); return; }
    try {
      final r = await widget.api.get('/alerts');
      if (mounted && r is Map) setState(() => alertCount = (r['count'] as num?)?.toInt() ?? 0);
    } catch (_) {}
  }

  Future<void> _lic({bool first = false}) async {
    try {
      final l = await widget.api.get('/license');
      if (!mounted) return;
      setState(() {
        lic = l as Map<String, dynamic>;
        // An expired copy still opens and still reads the shop's data: the red bar says the
        // trial ended and the server refuses every write. The activation screen is one click
        // away and the owner can come back from it.
      });
    } catch (_) {}
  }
  Api get api => widget.api;

  Future<void> _loadPhoto() async {
    try {
      final r = await api.get('/profile/photo');
      final d = r is Map ? r['data'] as String? : null;
      if (mounted) setState(() => api.photo = d == null ? null : base64Decode(d));
    } catch (_) {/* no picture is fine */}
  }

  Future<void> _photoDialog() async {
    await showDialog(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(scrollable: true, 
      title: const Text('صورتي'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        CircleAvatar(radius: 56, backgroundColor: Brand.primary, backgroundImage: api.photo != null ? MemoryImage(api.photo!) : null, child: api.photo == null ? const Icon(Icons.person, size: 56, color: Colors.white) : null),
        const SizedBox(height: 8),
        Text(api.name),
      ]),
      actions: [
        if (api.photo != null) TextButton(key: const Key('removeMyPhoto'), onPressed: () async {
          try { await api.delete('/profile/photo'); } catch (_) { if (ctx.mounted) toast(ctx, 'تعذر حذف الصورة. اتأكد من الاتصال بالسيرفر وجرّب تاني.', error: true); return; }
          setState(() => api.photo = null); setD(() {});
        }, child: const Text('شيل الصورة')),
        TextButton(key: const Key('pickMyPhoto'), onPressed: () async {
          try {
            final raw = await pickImageBytes();
            if (raw == null) return;
            final small = await shrinkImage(raw, side: 160);
            await api.put('/profile/photo', {'data': base64Encode(small)});
            setState(() => api.photo = small); setD(() {});
          } catch (_) { if (ctx.mounted) toast(ctx, 'تعذر حفظ الصورة. اختار ملف PNG أو JPG سليم وجرّب تاني.', error: true); }
        }, child: Text(api.photo == null ? 'اختار صورة' : 'غيّر الصورة')),
        FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('تم')),
      ],
    )));
  }

  final _scaffoldKey = GlobalKey<ScaffoldState>();


  @override
  Widget build(BuildContext context) {
    final owner = widget.api.role == 'OWNER';
    if (!activityReady) {
      return Scaffold(body: Center(child: activityError == null
          ? const CircularProgressIndicator()
          : Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(activityError!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(key: const Key('retryActivities'), onPressed: _loadActivities, child: const Text('جرّب تاني')),
            ]))));
    }
    if (showAct && lic != null) {
      return ActivationScreen(
        api: widget.api, status: lic!,
        onActivated: () { setState(() => showAct = false); _lic(); },
        skipLabel: lic!['mode'] == 'expired' ? 'رجوع' : null,
        onSkip: () => setState(() => showAct = false));
    }

    // مكان صفحة التنبيهات في القايمة، عشان زر «افتح التنبيهات» في المخزون يودّي عليها
    var alertsIdx = -1;
    final pages = <(String, IconData, Widget)>[
      // صفحة البداية: أرقام كبيرة وزرار واحد «بيع جديد»
      if (api.can('sell')) ('الرئيسية', Icons.home_outlined, HomeScreen(api: api,
        onNewSale: () => goTo('البيع'),
        onOpenShift: () => goTo('الوردية'))),
      if (api.can('sell')) ('البيع', Icons.point_of_sale, CashierScreen(api: api, kayan: _kayan)),
      if (api.can('items_edit')) ('الأصناف', Icons.inventory_2, ItemsScreen(api: api)),
      // A tab for each store; only once the till is paired with the office, since before that there is one shop store.
      if (api.can('sell') && _kayan.state.configured) ('المخازن', Icons.warehouse_outlined, StoresScreen(api: api)),
      if (api.can('stock_manage')) ('المخزون', Icons.warehouse, StockScreen(api: api,
        onOpenAlerts: () { if (alertsIdx >= 0 && mounted) setState(() => i = alertsIdx); })),
      if (api.can('sell') || api.can('shifts_all')) ('الوردية', Icons.access_time, ShiftScreen(api: api)),
      if (api.can('purchase')) ('الشراء', Icons.shopping_cart_outlined, PurchasesScreen(api: api)),
      if (api.can('reports')) ('فواتير البيع', Icons.receipt_long, InvoicesScreen(api: api)),
      if (api.can('purchase')) (alertCount > 0 ? 'التنبيهات ($alertCount)' : 'التنبيهات', Icons.notification_important_outlined, AlertsScreen(api: api)),
      if (api.can('reports')) ('التقارير', Icons.bar_chart, ReportsScreen(api: api)),
      if (api.can('reports')) ('المصروفات', Icons.payments_outlined, ExpensesScreen(api: api)),
      // الخزنة والبنك: متقترن بالمروه بتقول إن الحسابات هناك، ومابتفتحش حساب موازي هنا
      if (api.can('reports')) ('الخزنة والبنك', Icons.savings_outlined, AccountsScreen(api: api, linked: _kayan.state.configured)),
      // a key per kind: without it Flutter reuses the customers screen's state and the suppliers list shows customers
      if (api.can('reports')) ('العملاء', Icons.people_alt_outlined, PartiesScreen(key: const ValueKey('parties-CUSTOMER'), api: api, kind: 'CUSTOMER')),
      if (api.can('reports')) ('الموردون', Icons.local_shipping_outlined, PartiesScreen(key: const ValueKey('parties-SUPPLIER'), api: api, kind: 'SUPPLIER')),
      if (owner) ('سجل العمليات', Icons.fact_check_outlined, AuditScreen(api: api)),
      if (owner) ('المستخدمون', Icons.group, UsersScreen(api: api)),
      if (owner) ('الطباعة', Icons.print_outlined, PrintingScreen(api: api)),
      if (owner) ('الإعدادات', Icons.settings, SettingsScreen(api: api, prefs: widget.prefs)),
    ];
    alertsIdx = pages.indexWhere((p) => p.$1.startsWith('التنبيهات'));
    pageTitles = [for (final p in pages) p.$1];
    if (i >= pages.length) i = 0;
    final pr = widget.prefs;
    const rail = Brand.navy;
    Widget railBtn(IconData ic, String tip, VoidCallback? f, {Key? key}) =>
        IconButton(key: key, tooltip: tip, color: Colors.white, disabledColor: Colors.white24, icon: Icon(ic, size: 20), onPressed: f);
    /// زرار التنبيهات: جرس ظاهر في كل الشاشات، وعليه شارة بعدد التنبيهات المفتوحة (نواقص وحد إعادة الطلب).
    /// بيظهر بس للي مسموح له يشوف التنبيهات، وبيعمل نفس اللي بيحصل من القايمة: بيفتح صفحة التنبيهات.
    Widget bell() => IconButton(
      key: const Key('alertsBell'),
      tooltip: alertCount > 0 ? 'التنبيهات ($alertCount)' : 'التنبيهات',
      color: Colors.white,
      onPressed: () { if (alertsIdx >= 0) setState(() => i = alertsIdx); },
      icon: SizedBox(
        width: 30, height: 26,
        child: Stack(clipBehavior: Clip.none, children: [
          const Positioned(bottom: 0, right: 2, child: Icon(Icons.notifications_none, size: 24, color: Colors.white)),
          if (alertCount > 0) Positioned(
            key: const Key('alertsBadge'),
            top: 0, left: 0,
            child: Container(
              constraints: const BoxConstraints(minWidth: 17),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(color: Brand.amber, borderRadius: BorderRadius.circular(9)),
              child: Text(alertCount > 99 ? '99+' : '$alertCount', textAlign: TextAlign.center, textDirection: TextDirection.ltr,
                  style: const TextStyle(color: Brand.navyDeep, fontSize: 11, fontWeight: FontWeight.w800, height: 1.3)),
            ),
          ),
        ]),
      ),
    );
    final narrow = MediaQuery.sizeOf(context).width < 600;
  /// القايمة نفسها: كل الشاشات، وبعدها حجم الخط والوضع الداكن والخروج. نفس الحاجة في الشريط الجانبي وعلى الموبايل.
  Widget navPanel() => Column(children: [
        Container(
          color: Brand.navyDeep,
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Expanded(child: ShopBrand(
              api: api, logoHeight: 34, nameStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16),
              fallback: Row(children: [
                Image.asset('assets/branding/almarwa-emblem-dark.png', height: 34, errorBuilder: (_, __, ___) => const SizedBox(height: 34)),
                const SizedBox(width: 10),
                const Expanded(child: Text('المروه لايت', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16))),
              ]),
            )),
            if (alertsIdx >= 0) bell(),
            InkWell(key: const Key('myPhoto'), customBorder: const CircleBorder(), onTap: _photoDialog, child: Tooltip(message: 'صورتي', child: Container(
              width: 52, height: 52,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.amber, width: 2), color: Brand.primary),
              child: ClipOval(child: api.photo != null
                  ? Image.memory(api.photo!, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Icon(Icons.person, color: Colors.white))
                  : const Icon(Icons.person, color: Colors.white)),
            ))),
          ]),
        ),
        if (api.multipleActivities) Container(color: Brand.navyDeep, padding: const EdgeInsets.fromLTRB(8, 0, 8, 8), alignment: AlignmentDirectional.centerStart, child: _switcher(light: true)),
        AnimatedBuilder(animation: _kayan, builder: (_, __) => _kayan.state.configured
          ? Container(color: Brand.navyDeep, padding: const EdgeInsets.fromLTRB(10, 0, 10, 10), alignment: AlignmentDirectional.centerStart,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                KayanStatusChip(state: _kayan.state, onTap: owner ? () => _openKayan() : null),
                // آخر محاولة إرسال: سطر ثابت، بيفضل ظاهر حتى لو المكتب مش بيرد،
                // عشان الفشل مايضيعش في صمت.
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(lastSendLine(_kayan.lastAttempt),
                      key: const Key('lastSendAttempt'),
                      style: const TextStyle(color: Colors.white70, fontSize: 11)),
                ),
              ]))
          : const SizedBox.shrink()),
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
                  onTap: () { setState(() => i = n); if (narrow) Navigator.maybePop(context); },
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
        const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: AlmarwaMark(light: true, height: 44)),
        const Divider(color: Colors.white24, height: 1),
        Material(color: Colors.transparent, child: ListTile(
          dense: true,
          key: const Key('logout'),
          leading: const Icon(Icons.logout, color: Colors.white, size: 20),
          title: Text('خروج (${api.name})', style: const TextStyle(color: Colors.white), overflow: TextOverflow.ellipsis),
          onTap: widget.onLogout,
        )),
  ]);
    final topMode = menuPrefs.top || MediaQuery.sizeOf(context).width < 700; // phone: always the top bar
    // موبايل: الهيدر مابيساعش أسماء الشاشات ورا الأيقونات الثابتة، فالقايمة بتدخل في درج بيتفتح من زرار واحد.
    return Scaffold(
      key: _scaffoldKey,
      endDrawer: narrow ? Drawer(width: 250, backgroundColor: rail, child: SafeArea(child: navPanel())) : null,
      body: Column(children: [
        LicenseBanner(lic: lic, onActivate: () => setState(() => showAct = true)),
        if (topMode) TopMenuBar(
          items: narrow ? const [] : [for (final x in pages) (x.$1, x.$2)], selected: i, onSelect: (n) => setState(() => i = n),
          leading: narrow
              ? IconButton(key: const Key('menuBtn'), tooltip: 'القايمة', color: Colors.white, icon: const Icon(Icons.menu),
                  onPressed: () => _scaffoldKey.currentState?.openEndDrawer())
              : (MediaQuery.sizeOf(context).width < 700 ? null : ShopBrand(api: api, logoHeight: 30, showName: false, fallback: Image.asset('assets/branding/almarwa-emblem-dark.png', height: 30, errorBuilder: (_, __, ___) => const SizedBox(height: 30)))),
          trailing: narrow ? [
            // على الموبايل: الجرس ومبدّل النشاط والصور بس؛ الباقي كله جوه القايمة
            if (alertsIdx >= 0) bell(),
            if (api.multipleActivities) _switcher(light: true),
            InkWell(key: const Key('myPhoto'), customBorder: const CircleBorder(), onTap: _photoDialog, child: Tooltip(message: 'صورتي', child: Container(
              width: 36, height: 36,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.amber, width: 2), color: Brand.primary),
              child: ClipOval(child: api.photo != null
                  ? Image.memory(api.photo!, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Icon(Icons.person, color: Colors.white))
                  : const Icon(Icons.person, color: Colors.white)),
            ))),
          ] : [
            // the connection to KAYAN: obvious when it is down, quiet when the till was never paired
            AnimatedBuilder(animation: _kayan, builder: (_, __) => Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: KayanStatusChip(state: _kayan.state, onTap: owner ? () => _openKayan() : null))),
            // the bell sits with the always-there buttons: the alerts page itself can scroll out of the strip
            if (alertsIdx >= 0) bell(),
            // settings is always one obvious click for the owner, even when the menu strip scrolls it out of view
            if (owner) railBtn(Icons.settings, 'الإعدادات', () => setState(() => i = pages.length - 1), key: const Key('settingsBtn')),
            if (api.multipleActivities) _switcher(light: true),
            InkWell(key: const Key('myPhoto'), customBorder: const CircleBorder(), onTap: _photoDialog, child: Tooltip(message: 'صورتي', child: Container(
              width: 40, height: 40,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.amber, width: 2), color: Brand.primary),
              child: ClipOval(child: api.photo != null
                  ? Image.memory(api.photo!, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Icon(Icons.person, color: Colors.white))
                  : const Icon(Icons.person, color: Colors.white)),
            ))),
            if (pr != null) railBtn(pr.dark ? Icons.light_mode : Icons.dark_mode, pr.dark ? 'الوضع الفاتح' : 'الوضع الداكن', () => pr.setDark(!pr.dark), key: const Key('themeBtn')),
            railBtn(Icons.logout, 'خروج (${api.name})', widget.onLogout, key: const Key('logout')),
            const AlmarwaMark(light: true, compact: true, height: 40),
          ],
        ),
        // على الموبايل/الشريط العلوي: نفس سطر آخر محاولة إرسال تحت الشريط،
        // بعرض الشاشة، بدل ما يزحم أزرار الشريط.
        if (topMode) AnimatedBuilder(animation: _kayan, builder: (_, __) => _kayan.state.configured
            ? Container(color: Brand.navyDeep, width: double.infinity, padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                alignment: AlignmentDirectional.centerStart,
                child: Text(lastSendLine(_kayan.lastAttempt), key: const Key('lastSendAttempt'),
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 11)))
            : const SizedBox.shrink()),
        Expanded(child: Row(children: [
          if (!topMode && !menuPrefs.hidden) Container(key: const Key('sideRail'), width: 220, color: rail, child: navPanel()),
          if (!topMode) const MenuHandle(),
          if (!topMode && menuPrefs.hidden && alertsIdx >= 0) Container(color: Brand.navy, child: bell()),
          // keyed on the activity: switching rebuilds every screen from nothing, so no old row or total can stay
          // A page asks for the minimum width it actually needs: the statement and the
          // invoice table lay themselves out for the window they are given, and asking for
          // 900 in an ~810-wide body cut their left column (the numbers, the status) off.
          Expanded(child: KeyedSubtree(key: ValueKey('activity-${api.activityId}'),
            child: narrow && pages[i].$3 is CashierScreen
              ? pages[i].$3
              : MinSizeScroll(minW: pageMinWidth(pages[i].$3), child: pages[i].$3))),
      ])),
      ]),
    );
  }
}
