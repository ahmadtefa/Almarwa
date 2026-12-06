import 'package:flutter/material.dart';

/// The trial has to be impossible to miss: a line at the top of every screen that
/// names the copy as a trial, says how many days are left, and shows the date it
/// ends — a count alone does not tell the owner when the shop stops selling.

String _dateOf(Object? iso) {
  final d = iso is String ? DateTime.tryParse(iso)?.toLocal() : null;
  if (d == null) return '';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

/// The date the trial (or the licence) ends, as the owner reads it: 2026-12-21.
String licenseEndDate(Map<String, dynamic>? lic) => _dateOf(lic?['trialEndsAt'] ?? lic?['expiresAt']);

/// The one line above the app: empty when the copy is licensed (nothing to warn about).
String licenseBannerText(Map<String, dynamic>? lic) {
  if (lic == null) return '';
  final mode = lic['mode'];
  if (mode == 'licensed') return '';
  final end = licenseEndDate(lic);
  if (mode == 'expired') {
    return end.isEmpty
        ? 'انتهت التجربة — البرنامج للعرض فقط، والبيع والتعديل واقفين لحد التفعيل.'
        : 'انتهت التجربة في $end — البرنامج للعرض فقط، والبيع والتعديل واقفين لحد التفعيل.';
  }
  final days = (lic['daysLeft'] as num?)?.toInt() ?? 0;
  return end.isEmpty ? 'نسخة تجريبية — فاضل $days يوم' : 'نسخة تجريبية — فاضل $days يوم (بتنتهي في $end)';
}

/// The bar itself. It stays on screen for the whole session, above the page, and
/// its «تفعيل» opens the activation screen.
class LicenseBanner extends StatelessWidget {
  const LicenseBanner({super.key, required this.lic, required this.onActivate});
  final Map<String, dynamic>? lic;
  final VoidCallback onActivate;

  @override
  Widget build(BuildContext context) {
    final text = licenseBannerText(lic);
    if (text.isEmpty) return const SizedBox.shrink();
    final expired = lic!['mode'] == 'expired';
    return Material(
      color: expired ? Colors.red.shade100 : Colors.amber.shade100,
      child: ListTile(
        key: const Key('licBanner'),
        dense: true,
        leading: Icon(expired ? Icons.lock_outline : Icons.timer_outlined, size: 20, color: Colors.black87),
        title: Text(text, key: const Key('licBannerText'), style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.w600)),
        trailing: TextButton(key: const Key('licActivate'), onPressed: onActivate, child: const Text('تفعيل')),
      ),
    );
  }
}
