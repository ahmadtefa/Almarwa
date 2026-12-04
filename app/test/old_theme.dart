import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// KAYAN look: navy structure, one blue action colour, IBM Plex Sans Arabic.
abstract final class OldBrand {
  static const navy = Color(0xFF203B60), navyDeep = Color(0xFF182D4B), primary = Color(0xFF1D5CD6), accent = Color(0xFF3B82E0);
  static const background = Color(0xFFF4F4F5), soft = Color(0xFFE9F0FD);
  static const amber = Color(0xFFF59E0B), sky = Color(0xFF38BDF8), green = Color(0xFF10B981), money = Color(0xFF1B7F3B);
  // One meaning, one colour, on every screen: a debt is danger, settled is ok, something to watch is warn,
  // cancelled or inactive is mute. Always shown with a word next to it (see table.dart), never colour alone.
  static const danger = Color(0xFFC62828), ok = Color(0xFF1B7F3B), warn = Color(0xFFB45309), mute = Color(0xFF6B7280);
  static const zebra = Color(0xFFFAFBFC), hair = Color(0xFFEEF1F5);
  static const family = 'IBMPlexSansArabic';
}

const List<double> kOldSteps = [0.9, 1.0, 1.05, 1.15, 1.25, 1.4];

double oldNormalizeScale(double v) {
  if (v.isNaN || v.isInfinite || v <= 0) return 1.0;
  return double.parse(v.clamp(0.9, 1.4).toStringAsFixed(2));
}

/// Next step (+1 larger, -1 smaller) or null at the end of the range.
double? oldStepScale(double cur, int dir) {
  final v = oldNormalizeScale(cur);
  if (dir > 0) {
    for (final s in kOldSteps) { if (s > v + 0.001) return s; }
    return null;
  }
  for (final s in kOldSteps.reversed) { if (s < v - 0.001) return s; }
  return null;
}

String oldScalePercent(double s) => '${(oldNormalizeScale(s) * 100).round()}%';

ThemeData buildOldTheme(Brightness b) {
  final light = b == Brightness.light;
  final scheme = light
      ? ColorScheme.fromSeed(seedColor: OldBrand.primary, brightness: b).copyWith(
          primary: OldBrand.primary, onPrimary: Colors.white, secondary: OldBrand.accent, primaryContainer: OldBrand.soft, onPrimaryContainer: OldBrand.navy,
          surface: Colors.white, surfaceContainerLowest: OldBrand.background, error: const Color(0xFFC62828))
      : ColorScheme.fromSeed(seedColor: OldBrand.sky, brightness: b).copyWith(
          primary: OldBrand.sky, onPrimary: const Color(0xFF0B1E33), secondary: const Color(0xFFFBBF24), tertiary: const Color(0xFF4ADE80),
          surface: const Color(0xFF16263C), surfaceContainerLowest: const Color(0xFF0F1B2D), primaryContainer: const Color(0xFF1F3A5C), onPrimaryContainer: Colors.white,
          // the same meanings as the light theme, in a shade that still reads on a dark page: debt red, settled green
          error: const Color(0xFFF87171), onError: const Color(0xFF3A0A0A), onSurface: const Color(0xFFE8EEF7));
  final border = light ? const Color(0xFFD9DEE6) : const Color(0xFF2B4466);
  final theme = ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: scheme,
    fontFamily: OldBrand.family,
    scaffoldBackgroundColor: scheme.surfaceContainerLowest,
    dividerColor: border,
    cardTheme: CardThemeData(color: scheme.surface, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: border))),
    // Roomy fields: the label always sits above the text (never on the border over what is typed),
    // with enough padding that a larger text size does not make the two touch.
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      isDense: false,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      labelStyle: const TextStyle(fontWeight: FontWeight.w600),
      floatingLabelStyle: const TextStyle(fontWeight: FontWeight.w700),
      helperMaxLines: 3,
      errorMaxLines: 3,
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)), minimumSize: const Size(64, 44))),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)), minimumSize: const Size(64, 44))),
    appBarTheme: AppBarTheme(backgroundColor: OldBrand.navy, foregroundColor: Colors.white, elevation: 0),
  );
  return theme.copyWith(textTheme: _oldTab(theme.textTheme));
}

/// Numbers get tabular figures: a column of money stops jumping when one row has a 1 and the next has an 8.
TextTheme _oldTab(TextTheme t) {
  TextStyle? f(TextStyle? s) => s?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
  return t.copyWith(
    displayLarge: f(t.displayLarge), displayMedium: f(t.displayMedium), displaySmall: f(t.displaySmall),
    headlineLarge: f(t.headlineLarge), headlineMedium: f(t.headlineMedium), headlineSmall: f(t.headlineSmall),
    titleLarge: f(t.titleLarge), titleMedium: f(t.titleMedium), titleSmall: f(t.titleSmall),
    bodyLarge: f(t.bodyLarge), bodyMedium: f(t.bodyMedium), bodySmall: f(t.bodySmall),
    labelLarge: f(t.labelLarge), labelMedium: f(t.labelMedium), labelSmall: f(t.labelSmall),
  );
}

/// The user's choices, kept on this PC: server address, light/dark and text size.
class OldPrefs extends ChangeNotifier {
  OldPrefs({this.dark = false, double scale = 1.0}) : scale = oldNormalizeScale(scale);
  bool dark;
  double scale;

  static Future<OldPrefs> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      return OldPrefs(dark: p.getBool('dark') ?? false, scale: p.getDouble('textScale') ?? 1.0);
    } catch (_) {
      return OldPrefs();
    }
  }

  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool('dark', dark);
      await p.setDouble('textScale', scale);
    } catch (_) {}
  }

  void setDark(bool v) { dark = v; notifyListeners(); _save(); }
  void bigger() { final n = oldStepScale(scale, 1); if (n != null) { scale = n; notifyListeners(); _save(); } }
  void smaller() { final n = oldStepScale(scale, -1); if (n != null) { scale = n; notifyListeners(); _save(); } }
  void resetScale() { scale = 1.0; notifyListeners(); _save(); }
}
