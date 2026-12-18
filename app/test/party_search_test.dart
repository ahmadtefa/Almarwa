import 'package:flutter_test/flutter_test.dart';

import 'package:almarwa_lite/party_search.dart';

/// بحث أطراف الحسابات: أي جزء من الاسم، أي ترتيب للكلمات، التليفون والكود، وبلا تشكيل ولا همزات.
void main() {
  final marwa = <String, dynamic>{'id': 1, 'name': 'مروة عبد الرحيم على قاسم', 'phone': '01005539595', 'code': 'C-100'};
  final ali = <String, dynamic>{'id': 2, 'name': 'علي حسن', 'phone': '01000000009'};
  final amr = <String, dynamic>{'id': 3, 'name': 'عمرو مصطفى', 'phone': '01115550000'};
  final all = [marwa, ali, amr];
  List<int> ids(String q) => [for (final h in searchParties(all, q)) h.party['id'] as int];

  test('أي جزء من الاسم: الأول أو الأوسط أو الأخير', () {
    expect(ids('قاسم'), [1]);
    expect(ids('عبد الرحيم'), [1]);
    expect(ids('الرحيم'), [1]);
    expect(ids('مرو').first, 1); // «مروة» قبل «عمرو»: بداية اسم أقرب من جزء في النص
    expect(ids('مصطفى'), [3]);
    expect(ids('مرو'), contains(3)); // أي جزء في أي موضع
  });

  test('كلمات بأي ترتيب', () {
    expect(ids('قاسم مروة'), [1]);
    expect(ids('الرحيم عبد'), [1]);
    expect(ids('حسن علي'), [2]);
  });

  test('التليفون والكود وأي جزء منهم', () {
    expect(ids('01005539595'), [1]);
    expect(ids('5539'), [1]);
    expect(ids('c-100'), [1]);
    expect(ids('٠١٠٠٠٠٠٠٠٠٩'), [2]); // أرقام عربية
  });

  test('بلا تشكيل ولا همزات ولا تاء مربوطة', () {
    final list = [<String, dynamic>{'id': 9, 'name': 'أحمد إبراهيم فاطمة', 'phone': '0100'}];
    List<int> f(String q) => [for (final h in searchParties(list, q)) h.party['id'] as int];
    expect(f('احمد'), [9]); // بدون همزة
    expect(f('أحمد'), [9]);
    expect(f('ابراهيم'), [9]);
    expect(f('إبراهيم'), [9]);
    expect(f('فاطمه'), [9]); // تاء مربوطة
    expect(f('أَحْمَد'), [9]); // بتشكيل
  });

  test('الأقرب في الاسم الأول: الاسم الكامل قبل بداية الكلمة قبل أي جزء', () {
    final list = [<String, dynamic>{'id': 1, 'name': 'حسن علي'}, <String, dynamic>{'id': 2, 'name': 'علي حسن'},
      <String, dynamic>{'id': 3, 'name': 'محسن علي'}];
    expect(ids3(list, 'علي حسن').first, 2); // الاسم بالكامل
    expect(ids3(list, 'حسن').first, 1); // بداية اسم
  });

  test('مفيش نتيجة لما مفيش تطابق', () {
    expect(searchParties(all, 'زغلول'), isEmpty);
    expect(searchParties(all, '').length, all.length); // بحث فاضي = الكل
  });
}

List<int> ids3(List<Map<String, dynamic>> list, String q) => [for (final h in searchParties(list, q)) h.party['id'] as int];
