import 'money.dart';
import 'print_actions.dart';
import 'printing_pdf.dart';

/// Shop details printed at the top of every receipt (settings + logo).
/// The name and logo are the open activity's own brand when it has one, else the shop's
/// («مروه للشنط» in the bags section, «مروه لايت للملابس» in clothes).
class ShopInfo {
  ShopInfo({this.name = '', this.footer = '', this.address = '', this.phone = '', this.logoB64});
  final String name, footer, address, phone;
  final String? logoB64;

  static ShopInfo fromSettings(Map<String, dynamic>? s, [String? logo]) => ShopInfo(
        name: '${s?['brandName'] ?? s?['shopName'] ?? ''}', footer: '${s?['receiptFooter'] ?? ''}',
        address: '${s?['shopAddress'] ?? ''}', phone: '${s?['shopPhone'] ?? ''}',
        logoB64: (s?['brandLogo'] as String?) ?? logo);

  /// فاتورة قديمة أو محل من غير براند قسم: الاسم واللوجو العامّين، ومفيش افتراض للوجو غيرهما.
  ShopInfo withBrand(Map? brand) {
    if (brand == null) return this;
    final n = '${brand['name'] ?? ''}'.trim();
    return ShopInfo(name: n.isEmpty ? name : n, footer: footer, address: address, phone: phone,
      logoB64: (brand['logo'] as String?) ?? logoB64);
  }
}

/// A saved sale (from GET /sales/:number) as a receipt. [reprint] marks it "نسخة".
/// الرأس بياخد براند الفاتورة نفسها (نسخة وقت الإصدار)، مش النشاط المفتوح وقت الطباعة:
/// فاتورة طُبعت في «شنط» بتفضل باسم ولوجو «شنط» لو المستخدم فتح قسم تاني أو القسم اتغيّر بعدها.
ReceiptData receiptFromSale(Map<String, dynamic> d, ShopInfo shop, {bool reprint = false}) => ReceiptData(
      shopName: shop.withBrand(d['brand'] as Map?).name, footer: shop.footer, address: shop.address, phone: shop.phone,
      logo: decodeLogo(shop.withBrand(d['brand'] as Map?).logoB64),
      number: d['number'], at: DateTime.tryParse('${d['at']}')?.toLocal() ?? DateTime.now(), cashier: '${(d['user'] as Map?)?['fullName'] ?? ''}',
      lines: [
        for (final l in (d['lines'] as List).cast<Map<String, dynamic>>())
          ReceiptLine('${l['item']['name']}${l['unitName'] != null ? ' (${l['unitName']})' : ''}', fmtQty(l['item']['unitType'] == 'WEIGHT', l['qty']), l['unitPricePiasters'],
              lineAmount(l['item']['unitType'] == 'WEIGHT', l['unitPricePiasters'], l['qty']) - (l['lineDiscountPiasters'] as int),
              code: '${l['item']['barcode'] ?? '#${l['item']['id']}'}'),
      ],
      subtotal: d['subtotalPiasters'], discount: d['discountPiasters'], total: d['totalPiasters'], cash: d['cashPiasters'], card: d['cardPiasters'], change: d['changePiasters'],
      wallet: (d['walletPiasters'] as int?) ?? 0, instapay: (d['instapayPiasters'] as int?) ?? 0,
      vatPct: d['vatPct'] as int? ?? 0, vatPiasters: d['vatPiasters'] as int? ?? 0,
      reprint: reprint);

/// A return result (POST /sales/:n/return) as a receipt. [lines] are what was returned, already named.
ReceiptData receiptFromReturn(Map<String, dynamic> r, List<ReceiptLine> lines, ShopInfo shop, {String cashier = '', bool reprint = false}) => ReceiptData(
      shopName: shop.name, footer: shop.footer, address: shop.address, phone: shop.phone, logo: decodeLogo(shop.logoB64),
      number: r['returnNumber'], refSale: r['number'], at: DateTime.tryParse('${r['at']}')?.toLocal() ?? DateTime.now(), cashier: cashier, reason: '${r['reason'] ?? ''}',
      lines: lines, subtotal: r['refundPiasters'], discount: 0, total: r['refundPiasters'], cash: r['refundCashPiasters'], card: r['refundCardPiasters'], change: 0,
      wallet: (r['refundWalletPiasters'] as int?) ?? 0, instapay: (r['refundInstapayPiasters'] as int?) ?? 0,
      isReturn: true, reprint: reprint);
