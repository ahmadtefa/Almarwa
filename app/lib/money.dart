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

/// Line amount in piasters. Weight items: price per kg, qty in grams (same rounding as the server).
int lineAmount(bool isWeight, int pricePiasters, int qty) =>
    isWeight ? (pricePiasters * qty / 1000).round() : pricePiasters * qty;

/// Invoice/receipt number as the customer knows it: 8 digits, zero padded (00000001).
/// A longer stored number (old data) shows as it is, never mangled.
/// Invoice numbers print and display as eight digits (Ahmed's ruling: eight, not ten).
String fmtInvNo(int n) => n.toString().padLeft(8, '0');

/// Quantity text: pieces as is, weight in kg (250 g -> "0.25").
String fmtQty(bool isWeight, int qty) {
  if (!isWeight) return '$qty';
  final t = (qty / 1000).toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return t;
}

/// Parses kg text ("0.25", "٠٫٢٥", "1.5") to grams; null when invalid or not > 0.
int? parseGrams(String input) {
  var t = input.trim().replaceAll('٫', '.').replaceAll(',', '.');
  const ar = '٠١٢٣٤٥٦٧٨٩';
  for (var i = 0; i < 10; i++) {
    t = t.replaceAll(ar[i], '$i');
  }
  final m = RegExp(r'^(\d+)(?:\.(\d{1,3}))?$').firstMatch(t);
  if (m == null) return null;
  final g = int.parse(m.group(1)!) * 1000 + int.parse((m.group(2) ?? '').padRight(3, '0'));
  return g > 0 ? g : null;
}

/// A server timestamp on the shop's own clock: the API sends UTC, the screen shows local time.
String fmtWhen(dynamic at) {
  final d = DateTime.tryParse('${at ?? ''}');
  if (d == null) return '${at ?? ''}';
  final l = d.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
}

/// سعر من التكلفة بنسبة ربح: التكلفة × (1 + النسبة/100)، لأقرب قرش. نفس حساب السيرفر بالظبط.
int priceFromCost(int costPiasters, num pct) {
  if (costPiasters <= 0 || pct < 0) return 0;
  return (costPiasters * (1 + pct / 100)).round();
}

/// سعر التقسيط لعدد شهور: سعر البيع (الكاش) × (1 + نسبة الشهر × الشهور / 100)، لأقرب قرش.
/// الأساس سعر البيع مش التكلفة: النسبة بتزيد على سعر الكاش اللي الصنف اتباع بيه.
int instalmentPrice(int salePiasters, num monthlyPct, int months) {
  if (salePiasters <= 0 || monthlyPct < 0 || months < 1) return 0;
  return (salePiasters * (1 + monthlyPct * months / 100)).round();
}
