import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// KAYAN look: navy structure, one blue action colour, IBM Plex Sans Arabic.
abstract final class Brand {
  static const navy = Color(0xFF203B60), navyDeep = Color(0xFF182D4B), primary = Color(0xFF1D5CD6), accent = Color(0xFF3B82E0);
  static const background = Color(0xFFF4F4F5), soft = Color(0xFFE9F0FD);
  static const amber = Color(0xFFF59E0B), sky = Color(0xFF38BDF8), green = Color(0xFF10B981), money = Color(0xFF1B7F3B);
  // One meaning, one colour, on every screen: a debt is danger, settled is ok, something to watch is warn,
  // cancelled or inactive is mute. Always shown with a word next to it (see table.dart), never colour alone.
  static const danger = Color(0xFFC62828), ok = Color(0xFF1B7F3B), warn = Color(0xFFB45309), mute = Color(0xFF6B7280);
  static const zebra = Color(0xFFFAFBFC), hair = Color(0xFFEEF1F5);
  // secondary / hint / helper text: 7.5:1 on white, 6.6:1 on the dark surface
  static const textSecondary = Color(0xFF4B5563), textSecondaryDark = Color(0xFFB9C6D8);
  static const fieldFill = Color(0xFFF1F4F9), fieldFillDark = Color(0xFF1F3350);
  static const family = 'IBMPlexSansArabic';
}

const List<double> kTextScaleSteps = [0.9, 1.0, 1.05, 1.15, 1.25, 1.4];

double normalizeScale(double v) {
  if (v.isNaN || v.isInfinite || v <= 0) return 1.0;
  return double.parse(v.clamp(0.9, 1.4).toStringAsFixed(2));
}

/// Next step (+1 larger, -1 smaller) or null at the end of the range.
double? stepScale(double cur, int dir) {
  final v = normalizeScale(cur);
  if (dir > 0) {
    for (final s in kTextScaleSteps) { if (s > v + 0.001) return s; }
    return null;
  }
  for (final s in kTextScaleSteps.reversed) { if (s < v - 0.001) return s; }
  return null;
}

String scalePercent(double s) => '${(normalizeScale(s) * 100).round()}%';

ThemeData buildTheme(Brightness b) {
  final light = b == Brightness.light;
  final scheme = light
      ? ColorScheme.fromSeed(seedColor: Brand.primary, brightness: b).copyWith(
          primary: Brand.primary, onPrimary: Colors.white, secondary: Brand.accent, primaryContainer: Brand.soft, onPrimaryContainer: Brand.navy,
          surface: Colors.white, surfaceContainerLowest: Brand.background, error: const Color(0xFFC62828))
      : ColorScheme.fromSeed(seedColor: Brand.sky, brightness: b).copyWith(
          primary: Brand.sky, onPrimary: const Color(0xFF0B1E33), secondary: const Color(0xFFFBBF24), tertiary: const Color(0xFF4ADE80),
          surface: const Color(0xFF16263C), surfaceContainerLowest: const Color(0xFF0F1B2D), primaryContainer: const Color(0xFF1F3A5C), onPrimaryContainer: Colors.white,
          // the same meanings as the light theme, in a shade that still reads on a dark page: debt red, settled green
          error: const Color(0xFFF87171), onError: const Color(0xFF3A0A0A), onSurface: const Color(0xFFE8EEF7));
  final border = light ? const Color(0xFFB4BCC8) : const Color(0xFF4A6586);
  // Secondary text colours, all >= 4.5:1 on their surface (checked in contrast_test.dart).
  final fieldFill = light ? Brand.fieldFill : Brand.fieldFillDark;
  InputBorder underline(Color c, double w) => UnderlineInputBorder(borderRadius: const BorderRadius.vertical(top: Radius.circular(8)), borderSide: BorderSide(color: c, width: w));
  final secondary = light ? Brand.textSecondary : Brand.textSecondaryDark;
  final theme = ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: scheme,
    fontFamily: Brand.family,
    scaffoldBackgroundColor: scheme.surfaceContainerLowest,
    dividerColor: border,
    dialogTheme: DialogThemeData(backgroundColor: scheme.surface, surfaceTintColor: Colors.transparent),
    listTileTheme: ListTileThemeData(subtitleTextStyle: TextStyle(color: secondary, fontSize: 13, fontFamily: Brand.family)),
    dataTableTheme: DataTableThemeData(headingTextStyle: TextStyle(fontWeight: FontWeight.w700, color: light ? Brand.navy : const Color(0xFFD6E2F2))),
    cardTheme: CardThemeData(color: scheme.surface, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: border))),
    // Roomy fields: the label always sits above the text (never on the border over what is typed),
    // with enough padding that a larger text size does not make the two touch.
    inputDecorationTheme: InputDecorationTheme(
      // filled box: the label sits INSIDE it above the typed text, so no box line ever runs through a label
      border: underline(border, 1.5),
      isDense: false,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      contentPadding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      labelStyle: TextStyle(fontWeight: FontWeight.w600, color: secondary),
      // the label sits on a patch of the dialog's own colour, so the box line never runs through its letters
      floatingLabelStyle: TextStyle(fontWeight: FontWeight.w700, color: light ? Brand.navy : const Color(0xFFD6E2F2)),
      hintStyle: TextStyle(color: secondary),
      helperStyle: TextStyle(color: secondary, fontSize: 12.5),
      prefixStyle: TextStyle(color: secondary), suffixStyle: TextStyle(color: secondary),
      counterStyle: TextStyle(color: secondary),
      filled: true, fillColor: fieldFill,
      enabledBorder: underline(border, 1.5), focusedBorder: underline(scheme.primary, 2.5),
      errorBorder: underline(scheme.error, 2), focusedErrorBorder: underline(scheme.error, 2.5), disabledBorder: underline(border.withValues(alpha: 0.5), 1),
      helperMaxLines: 3,
      errorMaxLines: 3,
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)), minimumSize: const Size(64, 44))),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)), minimumSize: const Size(64, 44))),
    appBarTheme: AppBarTheme(backgroundColor: Brand.navy, foregroundColor: Colors.white, elevation: 0),
  );
  return theme.copyWith(textTheme: _tabularFigures(theme.textTheme));
}

/// Numbers get tabular figures: a column of money stops jumping when one row has a 1 and the next has an 8.
TextTheme _tabularFigures(TextTheme t) {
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
class Prefs extends ChangeNotifier {
  Prefs({this.dark = false, double scale = 1.0}) : scale = normalizeScale(scale);
  bool dark;
  double scale;

  static Future<Prefs> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      return Prefs(dark: p.getBool('dark') ?? false, scale: p.getDouble('textScale') ?? 1.0);
    } catch (_) {
      return Prefs();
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
  void bigger() { final n = stepScale(scale, 1); if (n != null) { scale = n; notifyListeners(); _save(); } }
  void smaller() { final n = stepScale(scale, -1); if (n != null) { scale = n; notifyListeners(); _save(); } }
  void resetScale() { scale = 1.0; notifyListeners(); _save(); }
}
