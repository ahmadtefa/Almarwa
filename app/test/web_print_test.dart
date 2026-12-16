import 'package:almarwa_lite/print_actions.dart';
import 'package:flutter_test/flutter_test.dart';

/// في المتصفح مفيش طباعة تلقائية: الكروم بيفتح معاينة الطباعة من غير ضغطة من المستخدم، والتاب بيسيب يرد،
/// وفي نافذة تطبيق ده اللي بيتشاف كإن المتصفح قفل. زرار «طباعة الإيصال» جوه شاشة البيع هو اللي بيطبع.
void main() {
  test('الطباعة التلقائية بتتخطى في الويب وبتحصل عادي على سطح المكتب', () {
    expect(skipAutoPrint(isWeb: true, silent: true), isTrue);   // ويب + طباعة تلقائية = تتخطى
    expect(skipAutoPrint(isWeb: false, silent: true), isFalse); // سطح المكتب زي ما هو
    expect(skipAutoPrint(isWeb: true, silent: false), isFalse); // ضغطة المستخدم على «طباعة» بتطبع في الويب
    expect(skipAutoPrint(isWeb: false, silent: false), isFalse);
  });
}
