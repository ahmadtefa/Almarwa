import 'package:almarwa_lite/brand_mark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Almarwa mark shows the product name', (t) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: AlmarwaMark())));
    expect(find.text('المروه لايت'), findsOneWidget);
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: AlmarwaMark(compact: true))));
    expect(find.text('المروه لايت'), findsNothing);
  });
}
