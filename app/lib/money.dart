/// Money is integer piasters everywhere; never double math on totals.
String fmtMoney(int piasters) {
  final neg = piasters < 0;
  final a = piasters.abs();
  final whole = (a ~/ 100).toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');
  final frac = (a % 100).toString().padLeft(2, '0');
  return '${neg ? '-' : ''}$whole.$frac';
}

/// Parses "12", "12.5", "12.50", Arabic digits too. Returns null if invalid.
int? parseMoney(String input) {
  var t = input.trim().replaceAll('٫', '.').replaceAll(',', '');
  const ar = '٠١٢٣٤٥٦٧٨٩';
  for (var i = 0; i < 10; i++) {
    t = t.replaceAll(ar[i], '$i');
  }
  final m = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(t);
  if (m == null) return null;
  return int.parse(m.group(1)!) * 100 + int.parse((m.group(2) ?? '').padRight(2, '0'));
}
