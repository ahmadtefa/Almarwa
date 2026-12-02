import 'money.dart';
import 'print_actions.dart';
import 'printing_pdf.dart';

/// Shop details printed at the top of every receipt (settings + logo).
class ShopInfo {
  ShopInfo({this.name = '', this.footer = '', this.address = '', this.phone = '', this.logoB64});
  final String name, footer, address, phone;
  final String? logoB64;

  static ShopInfo fromSettings(Map<String, dynamic>? s, [String? logo]) => ShopInfo(
        name: '${s?['shopName'] ?? ''}', footer: '${s?['receiptFooter'] ?? ''}', address: '${s?['shopAddress'] ?? ''}', phone: '${s?['shopPhone'] ?? ''}', logoB64: logo);
}

/// A saved sale (from GET /sales/:number) as a receipt. [reprint] marks it "نسخة".
ReceiptData receiptFromSale(Map<String, dynamic> d, ShopInfo shop, {bool reprint = false}) => ReceiptData(
      shopName: shop.name, footer: shop.footer, address: shop.address, phone: shop.phone, logo: decodeLogo(shop.logoB64),
      number: d['number'], at: DateTime.tryParse('${d['at']}')?.toLocal() ?? DateTime.now(), cashier: '${(d['user'] as Map?)?['fullName'] ?? ''}',
      lines: [
        for (final l in (d['lines'] as List).cast<Map<String, dynamic>>())
          ReceiptLine('${l['item']['name']}${l['unitName'] != null ? ' (${l['unitName']})' : ''}', fmtQty(l['item']['unitType'] == 'WEIGHT', l['qty']), l['unitPricePiasters'],
              lineAmount(l['item']['unitType'] == 'WEIGHT', l['unitPricePiasters'], l['qty']) - (l['lineDiscountPiasters'] as int),
              code: '${l['item']['barcode'] ?? '#${l['item']['id']}'}'),
      ],
      subtotal: d['subtotalPiasters'], discount: d['discountPiasters'], total: d['totalPiasters'], cash: d['cashPiasters'], card: d['cardPiasters'], change: d['changePiasters'],
      vatPct: d['vatPct'] as int? ?? 0, vatPiasters: d['vatPiasters'] as int? ?? 0,
      reprint: reprint);

/// A return result (POST /sales/:n/return) as a receipt. [lines] are what was returned, already named.
ReceiptData receiptFromReturn(Map<String, dynamic> r, List<ReceiptLine> lines, ShopInfo shop, {String cashier = '', bool reprint = false}) => ReceiptData(
      shopName: shop.name, footer: shop.footer, address: shop.address, phone: shop.phone, logo: decodeLogo(shop.logoB64),
      number: r['returnNumber'], refSale: r['number'], at: DateTime.tryParse('${r['at']}')?.toLocal() ?? DateTime.now(), cashier: cashier, reason: '${r['reason'] ?? ''}',
      lines: lines, subtotal: r['refundPiasters'], discount: 0, total: r['refundPiasters'], cash: r['refundCashPiasters'], card: r['refundCardPiasters'], change: 0,
      isReturn: true, reprint: reprint);
