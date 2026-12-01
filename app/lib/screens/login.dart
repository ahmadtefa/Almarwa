import '../brand_mark.dart';
import '../shop_brand.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../lan.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../badge_scanner.dart';
import '../pass_field.dart';
import '../theme.dart';

/// Removes colour codes (and the stray replacement character the console leaves in front of them) from a log line.
String cleanLogLine(String l) => l.replaceAll(RegExp(r'[\u001b\ufffd]\[[0-9;]*[A-Za-z]|\[[0-9;]+m'), '').replaceAll('\ufffd', '').trim();

/// Last lines of the server log (C:\ProgramData\AlmarwaLite\server.log) so the real startup error is visible on the login screen.
String serverLogHint({String? logPath}) {
  if (kIsWeb) return '';
  try {
    final path = logPath ?? '${Platform.environment['ProgramData'] ?? r'C:\ProgramData'}\\AlmarwaLite\\server.log';
    final f = File(path);
    if (!f.existsSync()) return '\n\nملف السجل مش موجود ($path): يعني السيرفر ما بدأش خالص. شغّل «Almarwa Server» من قائمة Start.';
    final lines = const LineSplitter().convert(utf8.decode(f.readAsBytesSync(), allowMalformed: true)).map(cleanLogLine).where((l) => l.isNotEmpty).toList();
    final tail = lines.length > 8 ? lines.sublist(lines.length - 8) : lines;
    return '\n\nآخر سطور السجل ($path):\n${tail.join('\n')}';
  } catch (_) {
    return '';
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.api, required this.onDone, this.prefs});
  final Api api;
  final Prefs? prefs;
  final VoidCallback onDone;
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final u = TextEditingController(), p = TextEditingController(), oldP = TextEditingController(), newP = TextEditingController(), newP2 = TextEditingController(), url = TextEditingController();
  String? error;
  bool busy = false, changing = false, starting = false;
  int _tries = 0;
  Timer? _retry;
  final scanner = BadgeScanner();
  final clock = Stopwatch()..start();

  /// A cashier card is a Code128 barcode: the reader types it fast and presses Enter.
  bool _key(KeyEvent e) {
    if (!mounted || changing || busy || e is! KeyDownEvent) return false;
    final ms = clock.elapsedMilliseconds;
    if (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter) {
      final code = scanner.enter(ms);
      if (code != null) { _badge(code); return true; }
      return false;
    }
    final ch = e.character;
    if (ch != null && ch.isNotEmpty && ch.codeUnitAt(0) >= 32) scanner.char(ch, ms);
    return false;
  }

  Future<void> _badge(String code) async {
    u.clear(); p.clear();
    setState(() { busy = true; error = null; });
    try {
      widget.api.baseUrl = url.text.trim();
      await widget.api.badgeLogin(code);
      widget.onDone();
    } on ApiError catch (e) {
      setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _server() async {
    final t = TextEditingController(text: url.text);
    String? msg;
    final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(scrollable: true, 
      title: const Text('إعدادات الاتصال'),
      content: SizedBox(width: 380, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('عنوان السيرفر: على جهاز السيرفر سيبه http://localhost:3100. على باقي الأجهزة اكتب عنوان جهاز السيرفر مثل http://192.168.1.10:3100.'),
        const SizedBox(height: 8),
        TextField(key: const Key('server'), controller: t, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'عنوان السيرفر')),
        if (msg != null) Padding(padding: const EdgeInsets.only(top: 8), child: SelectableText(msg!)),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
        OutlinedButton(key: const Key('testServer'), onPressed: () async {
          final probe = Api(t.text.trim());
          try { await probe.get('/ping'); set(() => msg = 'الاتصال شغال.'); } on ApiError catch (e) { set(() => msg = e.message); }
        }, child: const Text('جرّب الاتصال')),
        FilledButton(key: const Key('saveServer'), onPressed: () => Navigator.pop(c, true), child: const Text('حفظ')),
      ],
    )));
    if (ok == true && mounted) {
      setState(() => url.text = t.text.trim());
      try { (await SharedPreferences.getInstance()).setString('serverUrl', url.text); } catch (_) {}
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    HardwareKeyboard.instance.removeHandler(_key);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    url.text = widget.api.baseUrl;
    HardwareKeyboard.instance.addHandler(_key);
    // remember the server address per PC (cashier PCs point at the shop server)
    SharedPreferences.getInstance().then((p) async {
      if (kIsWeb) return; // in a browser the server is the page's own address
      final saved = p.getString('serverUrl');
      if (saved != null && mounted) { setState(() => url.text = saved); return; }
      // first run on the server PC: the server may be on 3101.. if 3100 was busy
      final found = await widget.api.findLocalServer();
      if (found != null && mounted) { setState(() => url.text = found); return; }
      // not on the server PC: look for the server on the same network
      final lan = await localLanAddresses();
      final onLan = lan.isEmpty ? null : await findServerOnLan(lan);
      if (onLan != null && mounted) setState(() => url.text = onLan);
    }).catchError((_) {});
  }

  Future<void> _login({bool auto = false}) async {
    _retry?.cancel();
    if (!auto) _tries = 0;
    setState(() { busy = true; error = null; if (!auto) starting = false; });
    try {
      widget.api.baseUrl = url.text.trim();
      await widget.api.login(u.text.trim(), p.text);
      if (!kIsWeb) { try { (await SharedPreferences.getInstance()).setString('serverUrl', url.text.trim()); } catch (_) {} }
      if (widget.api.mustChangePassword) {
        oldP.text = p.text;
        setState(() => changing = true);
      } else {
        widget.onDone();
      }
    } on ApiError catch (e) {
      final local = url.text.contains('localhost') || url.text.contains('127.0.0.1');
      // first start after install takes a minute or two: wait and retry by itself instead of showing an error
      if (e.status == 0 && local && _tries < 36 && mounted) {
        _tries++;
        setState(() => starting = true);
        _retry = Timer(const Duration(seconds: 5), () { if (mounted) _login(auto: true); });
        return;
      }
      setState(() => error = e.status == 0 && local
          ? 'السيرفر لسه بيشتغل. أول تشغيل بعد التثبيت بياخد حوالي دقيقة. استنى وجرّب تاني، ولو فضلت الرسالة اعمل خروج ودخول لويندوز أو شغّل «Almarwa Server» من قائمة Start.${serverLogHint()}'
          : e.message);
    } finally {
      if (mounted) setState(() => busy = _retry?.isActive == true);
    }
  }

  Future<void> _change() async {
    if (newP.text != newP2.text) {
      setState(() => error = 'كلمتين المرور الجديدتين مش زي بعض. اكتبهم تاني بنفس الشكل بالظبط (دوس على العين عشان تشوف اللي كتبته).');
      return;
    }
    setState(() { busy = true; error = null; });
    try {
      await widget.api.changePassword(oldP.text, newP.text);
      widget.onDone();
    } on ApiError catch (e) {
      setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(children: [
       if (!kIsWeb) Positioned(top: 12, right: 12, child: IconButton(key: const Key('gear'), tooltip: 'إعدادات الاتصال', icon: const Icon(Icons.settings), onPressed: _server)),
       Center(
        child: SingleChildScrollView(child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ShopBrand(api: widget.api, logoHeight: 100, vertical: true, nameStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 22),
                fallback: Image.asset(Theme.of(context).brightness == Brightness.dark ? 'assets/branding/almarwa-logo-full-dark.png' : 'assets/branding/almarwa-logo-full.png', height: 110, errorBuilder: (_, __, ___) => Text('المروه لايت', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium))),
              const SizedBox(height: 24),
              if (!changing) ...[
                TextField(key: const Key('user'), controller: u, decoration: const InputDecoration(labelText: 'اسم المستخدم')),
                PassField(key: const Key('pass'), eyeKey: const Key('passEye'), controller: p, label: 'كلمة المرور', onSubmitted: (_) => _login()),
                const SizedBox(height: 16),
                FilledButton(key: const Key('loginBtn'), onPressed: busy ? null : _login, child: const Text('دخول')),
                const Padding(padding: EdgeInsets.only(top: 12), child: Text('الكاشير: امسح كارتك بالقارئ للدخول.', textAlign: TextAlign.center)),
              ] else ...[
                const Text('لازم تغيّر كلمة المرور قبل ما تبدأ.', textAlign: TextAlign.center),
                PassField(key: const Key('newpass'), eyeKey: const Key('newpassEye'), controller: newP, label: 'كلمة المرور الجديدة (8 على الأقل)'),
                PassField(key: const Key('newpass2'), controller: newP2, label: 'اكتب كلمة المرور الجديدة تاني للتأكيد', onSubmitted: (_) => _change()),
                const SizedBox(height: 16),
                FilledButton(key: const Key('changeBtn'), onPressed: busy ? null : _change, child: const Text('حفظ وكمّل')),
              ],
              if (starting && error == null) const Padding(padding: EdgeInsets.only(top: 12), child: Column(children: [
                LinearProgressIndicator(key: Key('starting')),
                SizedBox(height: 8),
                Text('السيرفر بيشتغل... أول مرة بعد التثبيت ممكن ياخد دقيقة أو اتنين. استنى، وهتدخل لوحدك.', textAlign: TextAlign.center),
              ])),
              const SizedBox(height: 20),
              const Center(child: AlmarwaMark(full: true, height: 110)),
              if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: SelectableText(error!, key: const Key('err'), style: const TextStyle(color: Colors.red))),
            ]),
          ),
        )),
      ),
      ]),
    );
  }
}
