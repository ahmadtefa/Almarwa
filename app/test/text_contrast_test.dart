import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:almarwa_lite/theme.dart';
import 'package:almarwa_lite/screens/table.dart';

/// وضوح الكتابة: كل لون نص في الثيم لازم يعدّي حد القراية (٤.٥:١) على الخلفيات اللي بيظهر عليها.
/// الرمادي الفاتح اللي كان بيتقرا بصعوبة هو اللي التست ده بيقفله.
void main() {
  double channel(double c) {
    final v = c / 255.0;
    return v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  }

  double luminance(Color c) {
    final r = (c.r * 255).roundToDouble(), g = (c.g * 255).roundToDouble(), b = (c.b * 255).roundToDouble();
    return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b);
  }

  double contrast(Color fg, Color bg) {
    final a = luminance(fg), b = luminance(bg);
    final hi = math.max(a, b), lo = math.min(a, b);
    return (hi + 0.05) / (lo + 0.05);
  }

  // الخلفيات اللي النص الغامق بيظهر عليها فعلاً
  const white = Color(0xFFFFFFFF);
  const zebra = Color(0xFFFAFBFC);
  const soft = Color(0xFFE9F0FD); // شريط رأس الجدول
  const page = Color(0xFFF4F4F5);

  void expectReadable(String what, Color fg, List<Color> bgs, {double atLeast = 4.5}) {
    for (final bg in bgs) {
      final c = contrast(fg, bg);
      expect(c, greaterThanOrEqualTo(atLeast),
        reason: '$what على خلفية ${bg.toARGB32().toRadixString(16)} تباينه ${c.toStringAsFixed(2)}:1 — لازم ${atLeast}:1 على الأقل');
    }
  }

  test('النص الرمادي الفاتح بقى مقروء على كل خلفيات البرنامج', () {
    expectReadable('mutedText', Brand.textSecondary, [white, zebra, soft, page]);
    expectReadable('faintText', const Color(0xFF4B5563), [white, zebra, soft, page]);
    expectReadable('Tone.mute', toneColor(Tone.mute), [white, zebra, soft, page]);
  });

  test('ألوان الحالات (مدفوع/متأخر/جاي) كلها مقروءة على أبيض', () {
    for (final t in Tone.values) {
      expectReadable('tone $t', toneColor(t), [white, zebra, page]);
    }
  });

  test('الوضع الليلي: الرمادي الفاتح لسه مقروء على خلفية غامقة', () {
    const darkSurface = Color(0xFF16263C);
    expectReadable('mutedText dark', const Color(0xFFB9C6D8), [darkSurface]);
    expectReadable('faintText dark', const Color(0xFFB9C6D8), [darkSurface]);
    expectReadable('Tone.mute dark', toneColor(Tone.mute, dark: true), [darkSurface]);
  });
}
