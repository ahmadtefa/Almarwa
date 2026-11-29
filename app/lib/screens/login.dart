import 'dart:convert';
import 'dart:io' show File, Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../api.dart';

/// Last lines of the server log (C:\ProgramData\AlmarwaLite\server.log) so the real startup error is visible on the login screen.
String serverLogHint({String? logPath}) {
  if (kIsWeb) return '';
  try {
    final path = logPath ?? '${Platform.environment['ProgramData'] ?? r'C:\ProgramData'}\\AlmarwaLite\\server.log';
    final f = File(path);
    if (!f.existsSync()) return '\n\nملف السجل مش موجود ($path): يعني السيرفر ما بدأش خالص. شغّل «Almarwa Server» من قائمة Start.';
    final lines = const LineSplitter().convert(utf8.decode(f.readAsBytesSync(), allowMalformed: true)).where((l) => l.trim().isNotEmpty).toList();
    final tail = lines.length > 8 ? lines.sublist(lines.length - 8) : lines;
    return '\n\nآخر سطور السجل ($path):\n${tail.join('\n')}';
  } catch (_) {
    return '';
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.api, required this.onDone});
  final Api api;
  final VoidCallback onDone;
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final u = TextEditingController(), p = TextEditingController(), oldP = TextEditingController(), newP = TextEditingController(), url = TextEditingController();
  String? error;
  bool busy = false, changing = false;

  @override
  void initState() {
    super.initState();
    url.text = widget.api.baseUrl;
    // remember the server address per PC (cashier PCs point at the shop server)
    SharedPreferences.getInstance().then((p) async {
      final saved = p.getString('serverUrl');
      if (saved != null && mounted) { setState(() => url.text = saved); return; }
      // first run on the server PC: the server may be on 3101.. if 3100 was busy
      final found = await widget.api.findLocalServer();
      if (found != null && mounted) setState(() => url.text = found);
    }).catchError((_) {});
  }

  Future<void> _login() async {
    setState(() { busy = true; error = null; });
    try {
      widget.api.baseUrl = url.text.trim();
      await widget.api.login(u.text.trim(), p.text);
      try { (await SharedPreferences.getInstance()).setString('serverUrl', url.text.trim()); } catch (_) {}
      if (widget.api.mustChangePassword) {
        oldP.text = p.text;
        setState(() => changing = true);
      } else {
        widget.onDone();
      }
    } on ApiError catch (e) {
      final local = url.text.contains('localhost') || url.text.contains('127.0.0.1');
      setState(() => error = e.status == 0 && local
          ? 'السيرفر لسه بيشتغل. أول تشغيل بعد التثبيت بياخد حوالي دقيقة. استنى وجرّب تاني، ولو فضلت الرسالة اعمل خروج ودخول لويندوز أو شغّل «Almarwa Server» من قائمة Start.${serverLogHint()}'
          : e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _change() async {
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
      body: Center(
        child: SingleChildScrollView(child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('المروه لايت', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 24),
              if (!changing) ...[
                TextField(key: const Key('server'), controller: url, decoration: const InputDecoration(labelText: 'عنوان السيرفر')),
                TextField(key: const Key('user'), controller: u, decoration: const InputDecoration(labelText: 'اسم المستخدم')),
                TextField(key: const Key('pass'), controller: p, obscureText: true, decoration: const InputDecoration(labelText: 'كلمة المرور'), onSubmitted: (_) => _login()),
                const SizedBox(height: 16),
                FilledButton(key: const Key('loginBtn'), onPressed: busy ? null : _login, child: const Text('دخول')),
              ] else ...[
                const Text('لازم تغيّر كلمة المرور قبل ما تبدأ.', textAlign: TextAlign.center),
                TextField(key: const Key('newpass'), controller: newP, obscureText: true, decoration: const InputDecoration(labelText: 'كلمة المرور الجديدة (8 على الأقل)')),
                const SizedBox(height: 16),
                FilledButton(key: const Key('changeBtn'), onPressed: busy ? null : _change, child: const Text('حفظ وكمّل')),
              ],
              if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: SelectableText(error!, key: const Key('err'), style: const TextStyle(color: Colors.red))),
            ]),
          ),
        )),
      ),
    );
  }
}
