import '../lan_discovery.dart';
import '../brand_mark.dart';
import '../shop_brand.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, Platform, Process, ProcessStartMode;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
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
    final log = tail.join('\n');
    // the private database refuses to start inside an elevated process: say what to do, in Arabic
    if (log.contains('administrative permissions')) {
      return '\n\nقاعدة البيانات رفضت تبدأ لأن السيرفر شغّال بصلاحيات «مسؤول» (Administrator). '
          'اقفل البرنامج وافتحه من قائمة Start بشكل عادي، ومتشغّلوش بـ«تشغيل كمسؤول».\n\nآخر سطور السجل ($path):\n$log';
    }
    return '\n\nآخر سطور السجل ($path):\n$log';
  } catch (_) {
    return '';
  }
}

/// Shown when the machine has no server at all: a reinstall is the only fix, and the words say so.
const String serverNotInstalledText =
    'السيرفر مش متثبت على الجهاز ده، فمفيش حاجة تتشغّل من البرنامج. سطّب «المروه لايت» تاني وخلي علامة «تثبيت السيرفر على هذا الجهاز» مفعّلة.';

/// Where the shop's own server launcher sits, next to the running program. Null when the server was not installed.
String? serverLauncherPath(String exePath, {bool Function(String)? exists}) {
  final dir = File(exePath).parent.path;
  final path = [dir, 'server', 'start-server.vbs'].join(Platform.pathSeparator);
  return (exists ?? (x) => File(x).existsSync())(path) ? path : null;
}

/// Starts the shop's own server from the program itself: null when it was started, otherwise the reason it was not.
Future<String?> startLocalServer({String? exePath, bool Function(String)? exists, Future<Object> Function(String, List<String>)? run}) async {
  final path = serverLauncherPath(exePath ?? Platform.resolvedExecutable, exists: exists);
  if (path == null) return serverNotInstalledText;
  try {
    await (run ?? (a, b) => Process.start(a, b, mode: ProcessStartMode.detached))('wscript.exe', [path]);
    return null;
  } catch (_) {
    return 'مش قادر أشغّل السيرفر من البرنامج. جرّب من قائمة Start: «Almarwa Server».';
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
  /// The screen could not reach the shop's own server on this PC: offer to start it instead of only explaining.
  bool localProblem = false, launching = false;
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

  bool searching = false, _lanTried = false;
  List<dynamic> switchTiles = const [];

  /// The quick-switch tiles appear only when at least one user has a PIN (the feature is off by default).
  Future<void> _loadSwitchTiles() async {
    try {
      final r = await widget.api.switchUsers();
      if (mounted) setState(() => switchTiles = r);
    } catch (_) { /* a server without this version just shows no tiles */ }
  }

  Future<void> _switchTap(Map<String, dynamic> user) async {
    final pin = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text('${user['fullName']}'),
      content: TextField(key: const Key('pinField'), controller: pin, autofocus: true, keyboardType: TextInputType.number, obscureText: true,
        decoration: const InputDecoration(labelText: 'الـ PIN'), onSubmitted: (_) => Navigator.pop(ctx, true)),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(key: const Key('pinGo'), onPressed: () => Navigator.pop(ctx, true), child: const Text('دخول'))],
    ));
    if (ok != true || !mounted) return;
    setState(() { busy = true; error = null; });
    try {
      widget.api.baseUrl = url.text.trim();
      await widget.api.switchLogin(user['id'] as int, pin.text.trim());
      widget.onDone();
    } on ApiError catch (e) {
      setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
  String? lanNote;

  /// Looks for the server on the shop network and fills + saves its address. Returns it, or null.
  Future<String?> _discover() async {
    if (mounted) setState(() { searching = true; lanNote = null; });
    final found = await findLanServer();
    if (!mounted) return found;
    setState(() {
      searching = false;
      if (found != null) { url.text = found; lanNote = 'لقينا السيرفر على $found واتحفظ العنوان.'; }
      else { lanNote = 'مش لاقي السيرفر في الشبكة. اتأكد إن جهاز السيرفر شغّال والبرنامج مفتوح عليه، وإن الجهازين على نفس الشبكة (واي فاي أو كابل)، وإن الفايروول مسمح بالبورت 3100. بعدها اضغط الترس فوق واكتب عنوان جهاز السيرفر بإيدك مثل http://192.168.1.10:3100.'; }
    });
    if (found != null) { try { (await SharedPreferences.getInstance()).setString('serverUrl', found); } catch (error) { debugPrint('serverUrl save failed: $error'); } }
    return found;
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
        OutlinedButton(key: const Key('findServer'), onPressed: () async {
          set(() => msg = 'بندوّر على السيرفر في الشبكة...');
          final f = await findLanServer();
          set(() { if (f != null) { t.text = f; msg = 'لقينا السيرفر: $f. اضغط حفظ.'; } else { msg = 'مش لاقي السيرفر في الشبكة. اتأكد إنه شغّال وعلى نفس الشبكة، أو اكتب عنوانه بإيدك.'; } });
        }, child: const Text('دوّر على السيرفر')),
        OutlinedButton(key: const Key('testServer'), onPressed: () async {
          final probe = Api(t.text.trim());
          try { await probe.get('/ping'); set(() => msg = 'الاتصال شغال.'); } on ApiError catch (e) { set(() => msg = e.message); }
        }, child: const Text('جرّب الاتصال')),
        FilledButton(key: const Key('saveServer'), onPressed: () => Navigator.pop(c, true), child: const Text('حفظ')),
      ],
    )));
    if (ok == true && mounted) {
      setState(() => url.text = t.text.trim());
      try { (await SharedPreferences.getInstance()).setString('serverUrl', url.text); } catch (error) { debugPrint('serverUrl save failed: $error'); }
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
    _loadSwitchTiles();
    HardwareKeyboard.instance.addHandler(_key);
    // remember the server address per PC (cashier PCs point at the shop server)
    SharedPreferences.getInstance().then((p) async {
      if (kIsWeb) return; // in a browser the server is the page's own address
      final saved = p.getString('serverUrl');
      if (saved != null && mounted) {
        setState(() => url.text = saved);
        // a saved shop-server address that no longer answers (new IP, server moved): look for the server by itself
        final isLocal = saved.contains('localhost') || saved.contains('127.0.0.1');
        if (!isLocal) {
          if (!await widget.api.reachable(saved) && mounted) await _discover();
        }
        return;
      }
      // first run on the server PC: the server may be on 3101.. if 3100 was busy
      final found = await widget.api.findLocalServer();
      if (found != null && mounted) { setState(() => url.text = found); return; }
      if (mounted) await _discover(); // a cashier PC: look for the server on the shop network
    }).catchError((_) {});
  }

  Future<void> _login({bool auto = false}) async {
    _retry?.cancel();
    if (!auto) _tries = 0;
    setState(() { busy = true; error = null; if (!auto) starting = false; });
    try {
      widget.api.baseUrl = url.text.trim();
      await widget.api.login(u.text.trim(), p.text);
      if (!kIsWeb) { try { (await SharedPreferences.getInstance()).setString('serverUrl', url.text.trim()); } catch (error) { debugPrint('serverUrl save failed: $error'); } }
      if (widget.api.mustChangePassword) {
        // a brand-new shop: the setup wizard takes the new password as its first step, so it is not asked twice here
        var fresh = false;
        try {
          final s = await widget.api.get('/setup/status') as Map<String, dynamic>;
          fresh = (s['setupDone'] as bool? ?? true) == false;
        } catch (error) { debugPrint('setup/status read failed: $error'); }
        if (fresh) { widget.onDone(); return; }
        oldP.text = p.text;
        setState(() => changing = true);
      } else {
        widget.onDone();
      }
    } on ApiError catch (e) {
      final local = url.text.contains('localhost') || url.text.contains('127.0.0.1');
      // cannot reach a shop-server address: look for the server on the network once, and retry if it was found elsewhere
      if (e.status == 0 && !local && !_lanTried && mounted) {
        _lanTried = true;
        final before = url.text.trim();
        final f = await _discover();
        if (f != null && f != before && mounted) { _login(); return; }
      }
      // first start after install takes a minute or two: wait and retry by itself instead of showing an error
      if (e.status == 0 && local && _tries < 36 && mounted) {
        _tries++;
        setState(() { starting = true; localProblem = true; });
        _retry = Timer(const Duration(seconds: 5), () { if (mounted) _login(auto: true); });
        return;
      }
      setState(() {
        localProblem = e.status == 0 && local;
        error = localProblem
            ? 'السيرفر لسه بيشتغل. أول تشغيل بعد التثبيت بياخد حوالي دقيقة. استنى وجرّب تاني، ولو فضلت الرسالة اضغط «تشغيل السيرفر».${serverLogHint()}'
            : e.message;
      });
    } finally {
      if (mounted) setState(() => busy = _retry?.isActive == true);
    }
  }

  /// Starts the local server from the program, waits for it to answer, then goes straight into the login.
  Future<void> _startServer() async {
    setState(() { launching = true; error = null; });
    final problem = await startLocalServer();
    if (problem != null) { setState(() { launching = false; error = problem; }); return; }
    // the first start after an install or a wipe builds the database: give it the same three minutes the retry loop gives
    for (var i = 0; i < 36; i++) {
      await Future<void>.delayed(const Duration(seconds: 5));
      if (!mounted) return;
      final found = await widget.api.findLocalServer();
      if (found == null) continue;
      setState(() { launching = false; starting = false; localProblem = false; error = null; url.text = found; });
      widget.api.baseUrl = found;
      if (u.text.trim().isNotEmpty && p.text.isNotEmpty) _login(auto: true);
      return;
    }
    if (!mounted) return;
    setState(() { launching = false; error = 'السيرفر اتشغّل بس لسه ماردّش. استنى دقيقة وجرّب تاني، أو شوف آخر سطور السجل.${serverLogHint()}'; });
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
                if (switchTiles.isNotEmpty) ...[
                  const Padding(padding: EdgeInsets.only(top: 12), child: Text('أو اضغط على اسمك واكتب الـ PIN:', textAlign: TextAlign.center)),
                  Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                    for (final t in switchTiles) OutlinedButton(key: Key('switchTile-${t['id']}'), onPressed: busy ? null : () => _switchTap(t as Map<String, dynamic>), child: Text('${t['fullName']}')),
                  ])),
                ],
              ] else ...[
                const Text('لازم تغيّر كلمة المرور قبل ما تبدأ.', textAlign: TextAlign.center),
                PassField(key: const Key('newpass'), eyeKey: const Key('newpassEye'), controller: newP, label: 'كلمة المرور الجديدة (10 على الأقل)'),
                PassField(key: const Key('newpass2'), controller: newP2, label: 'اكتب كلمة المرور الجديدة تاني للتأكيد', onSubmitted: (_) => _change()),
                const SizedBox(height: 16),
                FilledButton(key: const Key('changeBtn'), onPressed: busy ? null : _change, child: const Text('حفظ وكمّل')),
              ],
              if (searching) const Padding(padding: EdgeInsets.only(top: 12), child: Column(children: [LinearProgressIndicator(key: Key('searching')), SizedBox(height: 8), Text('بندوّر على السيرفر في الشبكة...', textAlign: TextAlign.center)])),
              if (lanNote != null) Padding(padding: const EdgeInsets.only(top: 12), child: SelectableText(lanNote!, key: const Key('lanNote'), textAlign: TextAlign.center)),
              if (starting && error == null) const Padding(padding: EdgeInsets.only(top: 12), child: Column(children: [
                LinearProgressIndicator(key: Key('starting')),
                SizedBox(height: 8),
                Text('السيرفر بيشتغل... أول مرة بعد التثبيت ممكن ياخد دقيقة أو اتنين. استنى، وهتدخل لوحدك.', textAlign: TextAlign.center),
              ])),
              const SizedBox(height: 20),
              const Center(child: AlmarwaMark(full: true, height: 110)),
              if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: SelectableText(error!, key: const Key('err'), style: const TextStyle(color: Colors.red))),
              // the obvious thing by itself: one button that starts the shop's own server and waits for it
              if (localProblem) Padding(padding: const EdgeInsets.only(top: 12), child: FilledButton.icon(
                key: const Key('startServer'), onPressed: launching ? null : _startServer,
                icon: launching ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.play_arrow),
                label: Text(launching ? 'بيشتغل…' : 'تشغيل السيرفر'))),
            ]),
          ),
        )),
      ),
      ]),
    );
  }
}
