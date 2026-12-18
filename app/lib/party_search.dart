/// بحث أسماء العملاء والموردين: يطابق أي جزء من الاسم (الأول/الأوسط/الأخير) والتليفون والكود،
/// بيتجاهل التشكيل والهمزات (أ إ آ → ا، ى → ي، ة → ه)، ويطلّع الأقرب في الاسم الأول.
library;

/// أرقام عربية-هندية (٠١٢…) → أرقام إنجليزي، عشان البحث بالتليفون يشتغل بالاتنين.
String asciiDigits(String s) {
  const map = {'٠': '0', '١': '1', '٢': '2', '٣': '3', '٤': '4', '٥': '5', '٦': '6', '٧': '7', '٨': '8', '٩': '9',
    '۰': '0', '۱': '1', '۲': '2', '۳': '3', '۴': '4', '۵': '5', '۶': '6', '۷': '7', '۸': '8', '۹': '9'};
  final b = StringBuffer();
  for (final ch in s.split('')) {
    b.write(map[ch] ?? ch);
  }
  return b.toString();
}

/// شكل موحّد للمقارنة: حروف صغيرة، من غير تشكيل ولا تطويل، وهمزات وألف مقصورة موحدة، ومسافات واحدة.
String partyNorm(String input) {
  var s = asciiDigits(input).toLowerCase();
  s = s.replaceAll(RegExp(r'[\u0610-\u061A\u064B-\u065F\u0670\u06D6-\u06ED]'), ''); // تشكيل
  s = s.replaceAll('\u0640', ''); // تطويل
  s = s.replaceAll(RegExp(r'[أإآٱٲٳ]'), 'ا');
  s = s.replaceAll('ى', 'ي');
  s = s.replaceAll('ئ', 'ي');
  s = s.replaceAll('ؤ', 'و');
  s = s.replaceAll('ة', 'ه');
  s = s.replaceAll(RegExp(r'[^a-z0-9\u0621-\u064A]+'), ' ');
  return s.trim().replaceAll(RegExp(r'\s+'), ' ');
}

String _digitsOnly(String s) => asciiDigits(s).replaceAll(RegExp(r'[^0-9]'), '');

/// نتيجة بحث: الطرف ودرجة قربه (الأصغر أقرب).
class PartyHit {
  const PartyHit(this.party, this.score);
  final Map<String, dynamic> party;
  final int score;
}

/// نتيجة البحث: كل كلمة في البحث لازم توجد في الاسم أو التليفون أو الكود (بأي ترتيب)،
/// والأقرب في الاسم بيطلع الأول: الاسم بالكامل، وبعده بداية كلمة، وبعده أي جزء، وأخيرًا التليفون/الكود.
List<PartyHit> searchParties(List<dynamic> all, String query) {
  final q = partyNorm(query);
  final tokens = q.isEmpty ? const <String>[] : q.split(' ');
  final hits = <PartyHit>[];
  for (final raw in all) {
    if (raw is! Map) continue;
    final p = Map<String, dynamic>.from(raw);
    final name = partyNorm('${p['name'] ?? ''}');
    final phone = _digitsOnly('${p['phone'] ?? ''}');
    final code = partyNorm('${p['code'] ?? ''}');
    if (tokens.isEmpty) { hits.add(PartyHit(p, 9)); continue; }
    final hay = '$name $phone $code';
    var ok = true;
    for (final t in tokens) {
      if (!hay.contains(t)) { ok = false; break; }
    }
    if (!ok) continue;
    final inName = tokens.every(name.contains);
    var score = 3;
    if (name == q) {
      score = 0;
    } else if (inName && name.split(' ').any((w) => tokens.every((t) => w.startsWith(t) || name.contains(t)))) {
      // بداية كلمة في الاسم: «مرو» تلاقي «مروة»
      score = name.split(' ').any((w) => tokens.any(w.startsWith)) ? 1 : 2;
    } else if (inName) {
      score = 2;
    }
    hits.add(PartyHit(p, score));
  }
  hits.sort((a, b) {
    if (a.score != b.score) return a.score.compareTo(b.score);
    return '${a.party['name']}'.compareTo('${b.party['name']}');
  });
  return hits;
}
