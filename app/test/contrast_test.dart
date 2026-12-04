import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/theme.dart';

double _lum(Color c) {
  double f(double v) => v <= 0.03928 ? v / 12.92 : _pow((v + 0.055) / 1.055);
  return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
}
double _pow(double x) { double r = 1; final n = 2.4; return r * (x == 0 ? 0 : _exp(n * _ln(x))); }
double _ln(double x) { double y = (x - 1) / (x + 1), s = 0, t = y; for (var i = 1; i < 80; i += 2) { s += t / i; t *= y * y; } return 2 * s; }
double _exp(double x) { double s = 1, t = 1; for (var i = 1; i < 40; i++) { t *= x / i; s += t; } return s; }
double ratio(Color a, Color b) { final l1 = _lum(a), l2 = _lum(b); return (l1 > l2 ? l1 + .05 : l2 + .05) / (l1 > l2 ? l2 + .05 : l1 + .05); }

void main() {
  for (final b in Brightness.values) {
    test('secondary text passes WCAG AA ($b)', () {
      final t = buildTheme(b);
      final bg = t.inputDecorationTheme.fillColor!, page = t.scaffoldBackgroundColor;
      final d = t.inputDecorationTheme;
      for (final c in [d.hintStyle!.color!, d.helperStyle!.color!, d.labelStyle!.color!, d.floatingLabelStyle!.color!, t.listTileTheme.subtitleTextStyle!.color!]) {
        expect(ratio(c, bg), greaterThanOrEqualTo(4.5), reason: '$c on surface');
        expect(ratio(c, t.colorScheme.surface), greaterThanOrEqualTo(4.5), reason: '$c on surface');
      }
    });
  }
  test('muted/faint table text passes AA on white and dark', () {
    expect(ratio(Brand.textSecondary, Colors.white), greaterThanOrEqualTo(4.5));
    expect(ratio(const Color(0xFF5B6472), Colors.white), greaterThanOrEqualTo(4.5));
    expect(ratio(const Color(0xFFA3B2C7), const Color(0xFF16263C)), greaterThanOrEqualTo(4.5));
  });
}
