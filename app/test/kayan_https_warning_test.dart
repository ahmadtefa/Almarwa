import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/kayan.dart';

/// شاشة الاقتران: العنوان اللي من غير https بيمشي على الشبكة من غير تشفير، فالشاشة تقولها للمدير قبل ما يقترن.
class _FakeApi extends Api {
  _FakeApi() : super('http://127.0.0.1:3210');

  @override
  Future<dynamic> get(String p, {Duration? timeout}) async {
    if (p == '/kayan/status') {
      return {
        'configured': false, 'connected': false, 'pending': 0, 'failed': 0, 'decisions': 0,
        'device': '', 'server': '', 'queue': [], 'returns': [], 'overwrites': [],
      };
    }
    return null;
  }
}

void main() {
  test('kayanNoHttps: أي عنوان من غير https بيتحذر، والفاضي لأ', () {
    expect(kayanNoHttps(''), isFalse);
    expect(kayanNoHttps('   '), isFalse);
    expect(kayanNoHttps('192.168.1.20:3000'), isTrue);
    expect(kayanNoHttps('http://192.168.1.20:3000'), isTrue);
    expect(kayanNoHttps('HTTPS://192.168.1.20:3000'), isFalse);
    expect(kayanNoHttps(' https://kayan.shop/api/v1 '), isFalse);
  });

  testWidgets('شاشة الاقتران بتحذر بالعربي لما العنوان من غير https، وبتهدي لما يتكتب', (t) async {
    await t.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: KayanScreen(api: _FakeApi()))));
    await t.pump(const Duration(milliseconds: 200));
    await t.pump(const Duration(milliseconds: 200));

    expect(find.byKey(const Key('kayanNoHttps')), findsNothing);

    await t.enterText(find.byKey(const Key('kayanServer')), '192.168.1.20:3000');
    await t.pump();
    expect(find.byKey(const Key('kayanNoHttps')), findsOneWidget);
    expect(find.textContaining('من غير تشفير'), findsOneWidget);
    expect(find.textContaining('https://'), findsWidgets);

    await t.enterText(find.byKey(const Key('kayanServer')), 'https://192.168.1.20:3000');
    await t.pump();
    expect(find.byKey(const Key('kayanNoHttps')), findsNothing);

    await t.pumpWidget(const SizedBox()); // الشاشة فيها مؤقت بيقرا الطابور، نقفله قبل ما التيست يخلص
  });
}
