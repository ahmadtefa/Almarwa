import 'dart:math';
import 'money.dart';

class CartLine {
  CartLine({required this.itemId, required this.name, required this.pricePiasters, this.qty = 1, this.lineDiscountPiasters = 0, this.isWeight = false, this.unitId, this.unitName, this.code = '', this.overridePricePiasters, this.priceList = 'RETAIL', this.blind = false, this.viaScale = false});
  /// The item was never received (or its cost was never typed), so the sale of it carries no real cost: the till
  /// warns about it. Nothing else changes, and the cashier is never shown a cost number.
  final bool blind;
  /// The weight came off a scale label (prefix + item code + weight), not off a code written on the product.
  /// The till says so on the line, so a label the scale printed for another item is caught by eye at once.
  bool viaScale;
  final int? unitId; // extra selling unit (carton...), null = the base piece
  final String? unitName;
  final String code; // printed on the receipt (the item's barcode, or #id when it has none)
  String get label => unitName == null ? name : '$name ($unitName)';
  final bool isWeight;
  final int itemId;
  final String name;
  int pricePiasters; // the list price (a quantity tier can change it while the line is open)
  /// Price typed during the sale (price_edit permission). null = sells at the list price.
  int? overridePricePiasters;
  int get effectivePricePiasters => overridePricePiasters ?? pricePiasters;
  int qty;
  int lineDiscountPiasters;
  /// RETAIL or WHOLESALE: which price list this line was sold on, kept with the line to the receipt and the reports.
  String priceList; // RETAIL / WHOLESALE / INSTALMENT: بيتغيّر لما الفاتورة تبقى تقسيط
  bool get isWholesale => priceList == 'WHOLESALE';
  int get total => lineAmount(isWeight, effectivePricePiasters, qty) - lineDiscountPiasters;
}

/// A line discount typed either as money or as a percent: the other side is computed and both are
/// shown. The percent is measured on the line before its discount (price x quantity).
class LineDiscount {
  const LineDiscount({required this.piasters, required this.percent});
  final int piasters;
  final double percent;
}

LineDiscount lineDiscountOf({required int lineGross, int? piasters, double? percent}) {
  if (lineGross <= 0) return const LineDiscount(piasters: 0, percent: 0);
  if (percent != null) {
    final p = percent.clamp(0, 100).toDouble();
    final money = (lineGross * p / 100).round().clamp(0, lineGross);
    return LineDiscount(piasters: money, percent: money * 100 / lineGross);
  }
  final money = (piasters ?? 0).clamp(0, lineGross);
  return LineDiscount(piasters: money, percent: money * 100 / lineGross);
}

class Cart {
  final List<CartLine> lines = [];
  /// When it was parked (shown in the held list).
  DateTime heldAt = DateTime.now();
  // No bit shifts here on purpose: on the web a shifted int is not the same number as on the phone
  // or on Windows (the browser build turned `1 << 40` into 0), so the bounds are written out.
  final String _id = '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${Random.secure().nextInt(2147483647).toRadixString(36)}';

  /// Idempotency key: the same cart content gives the same key, so a retry after a dropped
  /// connection returns the saved sale instead of making a second one. A changed cart gets a new key.
  String get clientKey {
    var h = 0x811c9dc5;
    for (final c in '${lines.map((l) => '${l.itemId}:${l.unitId ?? 0}:${l.qty}:${l.lineDiscountPiasters}:${l.overridePricePiasters ?? ''}').join(';')}|$discountPiasters'.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return '$_id-${h.toRadixString(36)}';
  }

  Map<String, dynamic> toJson() => {
        'discount': discountPiasters,
        'at': heldAt.millisecondsSinceEpoch,
        'lines': [for (final l in lines) {'id': l.itemId, 'name': l.name, 'uid': l.unitId, 'un': l.unitName, 'price': l.pricePiasters, 'qty': l.qty, 'w': l.isWeight, 'ld': l.lineDiscountPiasters, 'code': l.code, if (l.overridePricePiasters != null) 'ov': l.overridePricePiasters, if (l.isWholesale) 'pl': l.priceList}],
      };

  static Cart fromJson(Map<String, dynamic> j) {
    final c = Cart();
    c.discountPiasters = (j['discount'] as num?)?.toInt() ?? 0;
    final at = (j['at'] as num?)?.toInt();
    if (at != null) c.heldAt = DateTime.fromMillisecondsSinceEpoch(at);
    for (final l in (j['lines'] as List? ?? [])) {
      c.lines.add(CartLine(itemId: l['id'], name: l['name'], unitId: l['uid'], unitName: l['un'], pricePiasters: l['price'], qty: l['qty'], isWeight: l['w'] == true, lineDiscountPiasters: l['ld'] ?? 0, code: '${l['code'] ?? ''}', overridePricePiasters: (l['ov'] as num?)?.toInt(), priceList: '${l['pl'] ?? 'RETAIL'}'));
    }
    return c;
  }

  /// Updates prices from the server list (after a price change). Returns the names that changed.
  List<String> refreshPrices(Map<int, int> current, {Map<int, int> unitPrices = const {}}) {
    final changed = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      final p = l.unitId != null ? unitPrices[l.unitId] : current[l.itemId];
      if (p != null && p != l.pricePiasters) {
        lines[i] = CartLine(itemId: l.itemId, name: l.name, unitId: l.unitId, unitName: l.unitName, pricePiasters: p, qty: l.qty, lineDiscountPiasters: l.lineDiscountPiasters, isWeight: l.isWeight, code: l.code, overridePricePiasters: l.overridePricePiasters);
        if (l.overridePricePiasters == null) changed.add(l.label); // overridden lines keep the typed price silently
      }
    }
    return changed;
  }
  int discountPiasters = 0;

  /// [qty] is pieces, or grams for weight items.
  /// Any line on the cart whose item has no cost behind it: the till shows one quiet warning, never a cost number.
  bool get hasBlind => lines.any((l) => l.blind);

  void add(int id, String name, int price, {bool isWeight = false, int qty = 1, int? unitId, String? unitName, String code = '', String priceList = 'RETAIL', bool blind = false, bool viaScale = false}) {
    final i = lines.indexWhere((l) => l.itemId == id && l.unitId == unitId && l.priceList == priceList);
    if (i >= 0) {
      lines[i].qty += qty;
      lines[i].viaScale = lines[i].viaScale || viaScale;
      // كمية زادت وممكن تدخل شريحة سعر جديدة: السعر بيتحدّث، إلا لو الكاشير عدّله بإيده
      if (price > 0 && lines[i].overridePricePiasters == null) lines[i].pricePiasters = price;
    } else {
      lines.add(CartLine(itemId: id, name: name, pricePiasters: price, qty: qty, isWeight: isWeight, unitId: unitId, unitName: unitName, code: code, priceList: priceList, blind: blind, viaScale: viaScale));
    }
  }

  void setQty(int id, int qty, {int? unitId, int? price}) {
    if (qty <= 0) {
      lines.removeWhere((l) => l.itemId == id && l.unitId == unitId);
    } else {
      final l = lines.firstWhere((l) => l.itemId == id && l.unitId == unitId);
      l.qty = qty;
      // سعر شريحة الكمية بيتغيّر مع الكمية، إلا لو الكاشير عدّل السعر بإيده
      if (price != null && price > 0 && l.overridePricePiasters == null) l.pricePiasters = price;
    }
  }

  /// تحويل أسعار السطور لأسعار التقسيط (أو رجوعها للرف). السعر نفسه بييجي من السيرفر
  /// لأنه محسوب من التكلفة والنسب، والكاشير مايشوفش التكلفة.
  void applyInstalmentPrices(Map<String, int> priceByKey, {required bool on}) {
    for (final l in lines) {
      final p = priceByKey['${l.itemId}:${l.unitId ?? 0}'];
      if (on) {
        if (p == null) continue;
        l.priceList = 'INSTALMENT';
        l.overridePricePiasters = p; // للعرض والإجمالي؛ السيرفر بيحسب السعر بنفسه وقت البيع
      } else if (l.priceList == 'INSTALMENT') {
        l.priceList = 'RETAIL';
        l.overridePricePiasters = null;
      }
    }
  }

  int get subtotal => lines.fold(0, (a, l) => a + l.total);
  // max(0, ...) and not a clamped shift: the web build computed `1 << 40` as 0, which clamped every
  // total to 0.00 on a full cart in the browser (the Windows and test builds were right, the phone
  // browser was wrong). max() means the same thing on every platform.
  int get total => max(0, subtotal - discountPiasters);
  bool get isEmpty => lines.isEmpty;
  void clear() {
    lines.clear();
    discountPiasters = 0;
  }

  /// Held (parked) carts are kept in memory by the cashier screen.
  Map<String, dynamic> toSaleJson({required int cash, required int card, int wallet = 0, int instapay = 0, String? loyaltyPhone}) => {
        'clientKey': clientKey,
        if (loyaltyPhone != null && loyaltyPhone.trim().isNotEmpty) 'loyaltyPhone': loyaltyPhone.trim(),
        'lines': [for (final l in lines) {'itemId': l.itemId, if (l.unitId != null) 'unitId': l.unitId, 'qty': l.qty, 'lineDiscountPiasters': l.lineDiscountPiasters, 'unitPricePiasters': l.pricePiasters, 'priceList': l.priceList, if (l.overridePricePiasters != null) 'overridePricePiasters': l.overridePricePiasters}],
        'discountPiasters': discountPiasters,
        'cashPiasters': cash,
        'cardPiasters': card,
        // بتتبعت بس لو مستخدمة: فاتورة كاش/كارت زي ما هي بالحرف
        if (wallet > 0) 'walletPiasters': wallet,
        if (instapay > 0) 'instapayPiasters': instapay,
      };

  String describe() => lines.map((l) => '${l.label} × ${fmtQty(l.isWeight, l.qty)} = ${fmtMoney(l.total)}').join('\n');
}
