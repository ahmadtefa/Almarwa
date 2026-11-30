import 'package:flutter/material.dart';

/// The Almarwa product mark (small emblem + name). [light] = for the dark menu.
class AlmarwaMark extends StatelessWidget {
  const AlmarwaMark({super.key, this.light = false, this.compact = false, this.full = false, this.height = 22});
  final bool light, compact, full;
  final double height;
  @override
  Widget build(BuildContext context) {
    if (full) return Image.asset(key: const Key('almarwaMark'), light ? 'assets/branding/almarwa-logo-full-dark.png' : 'assets/branding/almarwa-logo-full.png', height: height, errorBuilder: (_, __, ___) => SizedBox(height: height));
    final color = light ? Colors.white70 : Theme.of(context).hintColor;
    return Row(key: const Key('almarwaMark'), mainAxisSize: MainAxisSize.min, children: [
      Image.asset(light ? 'assets/branding/almarwa-emblem-dark.png' : 'assets/branding/almarwa-emblem.png', height: height, errorBuilder: (_, __, ___) => SizedBox(height: height)),
      if (!compact) ...[const SizedBox(width: 6), Text('المروه لايت', style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600))],
    ]);
  }
}
