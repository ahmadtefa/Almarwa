import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'theme.dart';

/// قفل الجلسة بالخمول: تابلت الكاشير اللي اتساب مفتوح ما يفضلش يبيع باسم صاحبه.
///
/// الشاشة اللي جوه بتفضل زي ما هي — الفاتورة المفتوحة والمدخلات ما بتضيعش؛ القفل بيتحط فوقها
/// ويطلب كلمة السر، وبعدها بترجع تكمل من نفس المكان. قبل القفل بدقيقة بيظهر تنبيه فيه زرار «أكمل».
/// المدة بتتقرا من إعدادات المحل («قفل الجلسة بعد خمول»، الافتراضي ٣٠ دقيقة).
class SessionLock extends StatefulWidget {
  const SessionLock({super.key, required this.api, required this.child, this.idleMinutes});
  final Api api;
  final Widget child;
  /// للاختبار: مدة جاهزة بدل ما نقراها من السيرفر
  final int? idleMinutes;

  @override
  State<SessionLock> createState() => SessionLockState();
}

class SessionLockState extends State<SessionLock> {
  Timer? _timer;
  /// ثواني الخمول: بتزيد مع المؤقّت وبترجع صفر مع أي حركة (مش بنقيس بالساعة عشان التست يبقى دقيق)
  int _idleSeconds = 0;
  static const _tickSeconds = 15;
  int _minutes = 30;
  bool locked = false;
  bool warned = false;
  final _user = TextEditingController();
  final _pass = TextEditingController();
  String? _error;
  bool _busy = false;

  int get idleMinutes => _minutes;

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _timer = Timer.periodic(const Duration(seconds: _tickSeconds), (_) => _tick());
    SharedPreferences.getInstance().then((p) {
      final saved = p.getString('lastUsername');
      if (saved != null && mounted && _user.text.isEmpty) _user.text = saved;
    }).catchError((_) => null);
  }

  Future<void> _loadSettings() async {
    final fixed = widget.idleMinutes;
    if (fixed != null) { if (mounted) setState(() => _minutes = fixed); return; }
    try {
      final s = await widget.api.get('/settings');
      // مفيش إعدادات (مثلاً قبل ما المحل يظبط حاجة): بنكمل بالافتراضي بدل ما الشاشة تقع
      final n = s is Map ? (int.tryParse('${s['sessionIdleMinutes'] ?? ''}') ?? 30) : 30;
      if (mounted && n >= 1) setState(() => _minutes = n);
    } on ApiError { /* الإعداد مش متاح: بنستخدم الافتراضي */ }
  }

  /// أي حركة من المستخدم بترجّع العدّاد
  void touch() {
    _idleSeconds = 0;
  }

  void _tick() {
    if (locked) return;
    _idleSeconds += _tickSeconds;
    final limit = _minutes * 60;
    if (_idleSeconds >= limit) {
      setState(() => locked = true);
      return;
    }
    // تنبيه قبل القفل بدقيقة: المستخدم بيكمّل بضغطة، والمدخلات في مكانها
    if (!warned && _idleSeconds >= limit - 60) setState(() => warned = true);
  }

  Future<void> _unlock() async {
    final u = _user.text.trim(), p = _pass.text;
    if (u.isEmpty || p.isEmpty) { setState(() => _error = 'اكتب اسم المستخدم وكلمة السر.'); return; }
    setState(() { _busy = true; _error = null; });
    try {
      await widget.api.login(u, p);
      try { (await SharedPreferences.getInstance()).setString('lastUsername', u); } catch (error) { debugPrint('lastUsername save failed: $error'); }
      if (!mounted) return;
      setState(() { locked = false; warned = false; _busy = false; _pass.clear(); });
      _idleSeconds = 0;
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() { _busy = false; _error = e.message; });
    }
  }

  @override
  void dispose() { _timer?.cancel(); _user.dispose(); _pass.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => touch(),
      onPointerMove: (_) => touch(),
      onPointerSignal: (_) => touch(),
      child: Focus(
        onKeyEvent: (_, __) { touch(); return KeyEventResult.ignored; },
        child: Stack(children: [
          widget.child,
          if (warned && !locked) Positioned(
            top: 12, left: 12, right: 12,
            child: Material(color: Colors.transparent, child: Container(
              key: const Key('idleWarning'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: Brand.amber, borderRadius: BorderRadius.circular(8)),
              child: Row(children: [
                const Icon(Icons.lock_clock, size: 18, color: Brand.navyDeep),
                const SizedBox(width: 8),
                const Expanded(child: Text('الجلسة هتقفل بعد دقيقة من غير حركة. أي حاجة مفتوحة (فاتورة أو إدخال) هتفضل زي ما هي.',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Brand.navyDeep))),
                TextButton(key: const Key('idleStay'), onPressed: () => setState(() { warned = false; _idleSeconds = 0; }), child: const Text('أكمل')),
              ]),
            )),
          ),
          if (locked) Positioned.fill(child: _lockScreen()),
        ]),
      ),
    );
  }

  Widget _lockScreen() => Container(
    key: const Key('sessionLock'),
    color: Brand.navyDeep.withValues(alpha: 0.97),
    alignment: Alignment.center,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.lock_outline, size: 32),
        const SizedBox(height: 8),
        const Text('الجلسة اتقفلت لخمول', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        const SizedBox(height: 4),
        const Text('اكتب كلمة السر عشان تكمّل من نفس المكان — اللي كان مفتوح زي ما هو.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5)),
        const SizedBox(height: 12),
        TextField(key: const Key('lockUser'), controller: _user, decoration: const InputDecoration(labelText: 'اسم المستخدم'), textInputAction: TextInputAction.next),
        const SizedBox(height: 8),
        TextField(key: const Key('lockPass'), controller: _pass, obscureText: true, autofocus: true, decoration: const InputDecoration(labelText: 'كلمة السر'),
          onSubmitted: (_) => _unlock()),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, key: const Key('lockError'), style: const TextStyle(color: Brand.danger, fontSize: 12.5))),
        const SizedBox(height: 12),
        SizedBox(width: double.infinity, child: FilledButton(key: const Key('lockGo'), onPressed: _busy ? null : _unlock,
          child: Text(_busy ? 'بيدخل…' : 'دخول'))),
      ]))),
    ),
  );
}
