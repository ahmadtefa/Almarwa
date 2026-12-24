import 'scroll_area.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'api.dart';
import 'screens/login.dart';
import 'screens/setup.dart';
import 'screens/shell.dart';
import 'session_lock.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(AlmarwaApp(prefs: await Prefs.load()));
}

class AlmarwaApp extends StatefulWidget {
  const AlmarwaApp({super.key, this.api, this.prefs});
  final Api? api;
  final Prefs? prefs;
  @override
  State<AlmarwaApp> createState() => _AlmarwaAppState();
}

class _AlmarwaAppState extends State<AlmarwaApp> {
  late Api api = widget.api ?? Api(kIsWeb ? Uri.base.origin : const String.fromEnvironment('API_URL', defaultValue: 'http://localhost:3100'));
  late final Prefs prefs = widget.prefs ?? Prefs();
  bool loggedIn = false;
  bool needSetup = false;

  /// After sign-in: a shop that has not finished its three setup steps goes there first.
  Future<void> _afterLogin() async {
    setState(() => loggedIn = true);
    if (api.role != 'OWNER') return;
    try {
      final s = await api.get('/setup/status') as Map<String, dynamic>;
      if (!mounted) return;
      setState(() => needSetup = (s['setupDone'] as bool? ?? true) == false);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) => MaterialApp(
        title: 'المروه لايت',
        debugShowCheckedModeBanner: false,
        scrollBehavior: const AllDragScroll(),
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: prefs.dark ? ThemeMode.dark : ThemeMode.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(prefs.scale)),
          child: child!,
        ),
        home: loggedIn
            ? (needSetup
                ? SetupScreen(api: api, onDone: () => setState(() => needSetup = false))
                : SessionLock(api: api, child: Shell(api: api, prefs: prefs, onLogout: () { api.logout(); setState(() { loggedIn = false; needSetup = false; }); })))
            : LoginScreen(api: api, prefs: prefs, onDone: _afterLogin),
      ),
    );
  }
}
