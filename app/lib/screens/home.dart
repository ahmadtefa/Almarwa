import 'package:flutter/material.dart';

import '../api.dart';
import '../money.dart';
import 'table.dart';

/// صفحة البداية: أرقام النهارده كبيرة وواضحة، وزرار واحد كبير «بيع جديد».
/// مفيش أزرار كتير ولا تفاصيل: اللي بيقف على الكاشير عايز يعرف بياع بكام النهارده، ويدوس زرار واحد.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.api, required this.onNewSale, this.onOpenShift});
  final Api api;
  final VoidCallback onNewSale;
  final VoidCallback? onOpenShift;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool busy = true;
  int todayTotal = 0, todayCount = 0;   // مبيعات النهارده (لصاحب المحل والمدير)
  int shiftTotal = 0, shiftCount = 0;   // مبيعات الوردية (للكاشير)
  int receivables = 0, payables = 0;    // فلوس عند العملاء / علينا للموردين
  int lowStock = 0;                     // نواقص المخزون
  DateTime? shiftOpenedAt;
  bool shiftOpen = false;
  bool seeReports = false;

  @override
  void initState() {
    super.initState();
    seeReports = widget.api.can('reports');
    _load();
    widget.api.dataVersion.addListener(_reload);
  }

  void _reload() { if (mounted) _load(); }

  @override
  void dispose() { widget.api.dataVersion.removeListener(_reload); super.dispose(); }

  Future<void> _load() async {
    var t = 0, c = 0, st = 0, sc = 0, rec = 0, pay = 0, low = 0;
    DateTime? opened;
    var open = false;
    if (seeReports) {
      try {
        final r = await widget.api.get('/reports/daily');
        if (r is Map) { t = ((r['totalPiasters'] as num?) ?? 0).toInt(); c = ((r['count'] as num?) ?? 0).toInt(); }
      } on ApiError { /* التقارير مش متاحة: الأرقام تفضل صفر */ }
    }
    try {
      final r = await widget.api.get('/shift');
      if (r is Map) { open = true; opened = DateTime.tryParse('${r['openedAt']}'); }
    } on ApiError { /* مفيش وردية */ }
    if (open) {
      // مبيعات الوردية: الكاشير يشوفها لو صاحب المحل سامح بعرض الدرج، غير كده بنسيبها فاضية
      try {
        final r = await widget.api.get('/shift/summary');
        if (r is Map) { st = ((r['salesTotalPiasters'] as num?) ?? 0).toInt(); sc = ((r['salesCount'] as num?) ?? 0).toInt(); }
      } on ApiError { /* مش مسموح للكاشير */ }
    }
    if (seeReports) {
      try {
        final r = await widget.api.get('/parties/balances');
        if (r is Map) { rec = ((r['receivablesPiasters'] as num?) ?? 0).toInt(); pay = ((r['payablesPiasters'] as num?) ?? 0).toInt(); }
      } on ApiError { /* الحسابات اختيارية */ }
    }
    if (widget.api.can('purchase')) {
      try {
        final r = await widget.api.get('/alerts');
        if (r is Map) low = ((r['count'] as num?) ?? 0).toInt();
      } on ApiError { /* التنبيهات مش متاحة */ }
    }
    if (!mounted) return;
    setState(() {
      todayTotal = t; todayCount = c; shiftTotal = st; shiftCount = sc;
      receivables = rec; payables = pay; lowStock = low;
      shiftOpen = open; shiftOpenedAt = opened; busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (busy) return const Center(child: CircularProgressIndicator());
    final cards = <Widget>[
      if (seeReports) StatCard(keyName: 'statToday', label: 'مبيعات النهارده', value: fmtMoney(todayTotal), icon: Icons.point_of_sale, tone: todayTotal > 0 ? Tone.ok : null, word: todayTotal > 0 ? 'مبيعات' : 'لسه'),
      if (seeReports) StatCard(keyName: 'statTodayCount', label: 'عدد الفواتير النهارده', value: '$todayCount', icon: Icons.receipt_long),
      if (!seeReports) StatCard(keyName: 'statShift', label: 'مبيعات ورديتك', value: fmtMoney(shiftTotal), icon: Icons.point_of_sale, tone: shiftTotal > 0 ? Tone.ok : null),
      if (!seeReports) StatCard(keyName: 'statShiftCount', label: 'فواتير ورديتك', value: '$shiftCount', icon: Icons.receipt_long),
      if (seeReports) StatCard(keyName: 'statReceivables', label: 'فلوس عند العملاء', value: fmtMoney(receivables), icon: Icons.people_alt_outlined, tone: receivables > 0 ? Tone.bad : Tone.ok, word: receivables > 0 ? 'عليهم' : 'مسددين'),
      if (seeReports && widget.api.can('purchase')) StatCard(keyName: 'statPayables', label: 'فلوس علينا للموردين', value: fmtMoney(payables), icon: Icons.local_shipping_outlined, tone: payables > 0 ? Tone.warn : Tone.ok, word: payables > 0 ? 'لينا' : 'مسدد'),
      if (widget.api.can('purchase')) StatCard(keyName: 'statLow', label: 'أصناف محتاجة طلب', value: '$lowStock', icon: Icons.notification_important_outlined, tone: lowStock > 0 ? Tone.warn : Tone.ok, word: lowStock > 0 ? 'نواقص' : 'تمام'),
    ];
    return SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('أهلاً ${widget.api.name}', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 2),
      Text(shiftOpen ? 'وردية مفتوحة من ${fmtWhen(shiftOpenedAt)}' : 'مفيش وردية مفتوحة',
        style: TextStyle(fontSize: 13, color: mutedText(context))),
      const SizedBox(height: 14),
      StatStrip(cards: cards),
      const SizedBox(height: 22),
      // زرار واحد كبير: هو الشغل الأساسي في المحل
      Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: SizedBox(height: 68, width: double.infinity,
        child: FilledButton.icon(key: const Key('newSaleBig'), onPressed: widget.onNewSale,
          icon: const Icon(Icons.add_shopping_cart, size: 30), label: const Text('بيع جديد', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
          style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))))))),
      const SizedBox(height: 10),
      if (!shiftOpen) Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Card(
        color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF3A2A12) : const Color(0xFFFFF4E0),
        child: Padding(padding: const EdgeInsets.all(12), child: Column(children: [
          Row(children: [
            Icon(Icons.warning_amber_rounded, color: toneColorOf(context, Tone.warn)),
            const SizedBox(width: 8),
            const Expanded(child: Text('لازم تفتح وردية الأول عشان تبيع. من غير وردية مفيش درج ومفيش حساب للتكاش.', style: TextStyle(fontWeight: FontWeight.w600))),
          ]),
          const SizedBox(height: 8),
          Align(alignment: AlignmentDirectional.centerEnd, child: FilledButton(key: const Key('homeOpenShift'), onPressed: widget.onOpenShift, child: const Text('فتح الوردية'))),
        ])),
      ))),
    ])));
  }
}
