import 'money.dart';

class CartLine {
  CartLine({required this.itemId, required this.name, required this.pricePiasters, this.qty = 1, this.lineDiscountPiasters = 0, this.isWeight = false});
  final bool isWeight;
  final int itemId;
  final String name;
  final int pricePiasters;
  int qty;
  int lineDiscountPiasters;
  int get total => lineAmount(isWeight, pricePiasters, qty) - lineDiscountPiasters;
}

class Cart {
  final List<CartLine> lines = [];
  int discountPiasters = 0;

  /// [qty] is pieces, or grams for weight items.
  void add(int id, String name, int price, {bool isWeight = false, int qty = 1}) {
    final i = lines.indexWhere((l) => l.itemId == id);
    if (i >= 0) {
      lines[i].qty += qty;
    } else {
      lines.add(CartLine(itemId: id, name: name, pricePiasters: price, qty: qty, isWeight: isWeight));
    }
  }

  void setQty(int id, int qty) {
    if (qty <= 0) {
      lines.removeWhere((l) => l.itemId == id);
    } else {
      lines.firstWhere((l) => l.itemId == id).qty = qty;
    }
  }

  int get subtotal => lines.fold(0, (a, l) => a + l.total);
  int get total => (subtotal - discountPiasters).clamp(0, 1 << 40);
  bool get isEmpty => lines.isEmpty;
  void clear() {
    lines.clear();
    discountPiasters = 0;
  }

  /// Held (parked) carts are kept in memory by the cashier screen.
  Map<String, dynamic> toSaleJson({required int cash, required int card}) => {
        'lines': [for (final l in lines) {'itemId': l.itemId, 'qty': l.qty, 'lineDiscountPiasters': l.lineDiscountPiasters}],
        'discountPiasters': discountPiasters,
        'cashPiasters': cash,
        'cardPiasters': card,
      };

  String describe() => lines.map((l) => '${l.name} × ${fmtQty(l.isWeight, l.qty)} = ${fmtMoney(l.total)}').join('\n');
}
