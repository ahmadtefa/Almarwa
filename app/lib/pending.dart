import 'cart.dart';

/// فاتورة اتدفعت وما وصلتش للسيرفر.
///
/// بتتحفظ على الجهاز بنفس مفتاح الحماية من التكرار اللي اتولد وقت الدفع، فلو اتبعتت
/// مرتين (الشبكة قطعت والرد ضاع) السيرفر بيعرف إنها هي هي وميسجلهاش تاني.
class PendingSale {
  PendingSale({required this.payload, required this.cart, required this.at, this.error});

  /// اللي بيتبعت بالحرف للسيرفر: الأصناف والسعر والمدفوع ومفتاح التكرار.
  final Map<String, dynamic> payload;

  /// الفاتورة زي ما كانت على الشاشة: الإجمالي والطباعة والمراجعة.
  final Cart cart;

  /// وقت الدفع. الطابور بيتسجل بالترتيب ده.
  final DateTime at;

  /// آخر رد من السيرفر رفض الفاتورة (سعر اتغير، صنف اتوقف، ورد). مش بنحاول لوحدنا
  /// تاني عليها لحد ما حد يبص ويقرر، عشان ما نفضلش نضرب السيرفر بفاتورة مرفوضة.
  String? error;

  int get totalPiasters => cart.total;
  int get lineCount => cart.lines.length;

  Map<String, dynamic> toJson() => {
        'sale': payload,
        'cart': cart.toJson(),
        'at': at.toIso8601String(),
        if (error != null) 'error': error,
      };

  static PendingSale? fromJson(Object? j) {
    try {
      final m = Map<String, dynamic>.from(j as Map);
      return PendingSale(
        payload: Map<String, dynamic>.from(m['sale'] as Map),
        cart: Cart.fromJson(m['cart'] as Map<String, dynamic>),
        at: DateTime.tryParse('${m['at']}') ?? DateTime.now(),
        error: m['error'] as String?,
      );
    } catch (_) {
      return null; // سطر مش مقروء: يتشال بدل ما يوقف الطابور كله
    }
  }
}
