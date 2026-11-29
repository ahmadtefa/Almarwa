import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'api.dart';
import 'screens/login.dart';
import 'screens/shell.dart';

void main() => runApp(const AlmarwaApp());

class AlmarwaApp extends StatefulWidget {
  const AlmarwaApp({super.key, this.api});
  final Api? api;
  @override
  State<AlmarwaApp> createState() => _AlmarwaAppState();
}

class _AlmarwaAppState extends State<AlmarwaApp> {
  late Api api = widget.api ?? Api(const String.fromEnvironment('API_URL', defaultValue: 'http://localhost:3100'));
  bool loggedIn = false;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'المروه لايت',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(colorSchemeSeed: const Color(0xFF1B3A5C), useMaterial3: true),
      home: loggedIn
          ? Shell(api: api, onLogout: () => setState(() => loggedIn = false))
          : LoginScreen(api: api, onDone: () => setState(() => loggedIn = true)),
    );
  }
}
