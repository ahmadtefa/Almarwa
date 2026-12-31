import 'package:almarwa_lite/screens/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// بيع بالمبلغ: الزبون يقول «هات بـ٥٠ جنيه» — المبلغ بيتحوّل لوزن بسعر الكيلو، والإجمالي بيتشاف قبل التأكيد.
void main() {
  Future<void> open(WidgetTester t, {required int price, void Function(int grams)? got}) async {
    t.view.physicalSize = const Size(900, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: Builder(builder: (c) => TextButton(
      onPressed: () async {
        final r = await askWeightOrAmount(c, 'الوزن - كمون', pricePerKgPiasters: price);
        if (r != null) got?.call(r.grams);
      }, child: const Text('open'))))));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
  }

  testWidgets('٥٠ جنيه على صنف بكيلو ٣٢٠: الوزن ١٥٥ جرام والإجمالي ٤٩.٦٠', (t) async {
    int? grams;
    await open(t, price: 32000, got: (g) => grams = g);
    await t.enterText(find.byKey(const Key('wAmount')), '50');
    await t.pumpAndSettle();
    expect(find.textContaining('155 جرام'), findsOneWidget);
    expect(find.textContaining('49.60'), findsOneWidget);
    await t.tap(find.byKey(const Key('wOk')));
    await t.pumpAndSettle();
    expect(grams, 155);
  });

  testWidgets('المبلغ الفاضي أو غير الرقمي بيقول اكتب إيه', (t) async {
    await open(t, price: 32000);
    await t.enterText(find.byKey(const Key('wAmount')), 'abc');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wOk')));
    await t.pumpAndSettle();
    expect(find.textContaining('اكتب المبلغ بالأرقام'), findsOneWidget);
  });

  testWidgets('صنف من غير سعر كيلو: رسالة بتقول يسجّل السعر الأول', (t) async {
    await open(t, price: 0);
    await t.enterText(find.byKey(const Key('wAmount')), '50');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wOk')));
    await t.pumpAndSettle();
    expect(find.textContaining('سعر الكيلو مش متسجل'), findsOneWidget);
  });

  testWidgets('المبلغ الصغير بيرجّع أقل وزن مسموح (٥ جرام) مش صفر', (t) async {
    int? grams;
    await open(t, price: 100000, got: (g) => grams = g); // كيلو بـ١٠٠٠ جنيه
    await t.enterText(find.byKey(const Key('wAmount')), '1');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wOk')));
    await t.pumpAndSettle();
    expect(grams, 5);
  });
}
