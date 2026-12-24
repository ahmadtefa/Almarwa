import 'money.dart';

/// «المستحق» على عميل التقسيط زي ما بيتقرا في المحل: الأقساط اللي **حل ميعادها**،
/// زائد **القسط الجاي** اللي لسه قدامه. مش كل الباقي على الفواتير — الباقي ليه رقمه لوحده.
///
/// الرقم بيتحسب من سطور الأقساط نفسها اللي معروضة على الشاشة، فمستحيل يختلف مع الجدول اللي تحته.
class DueNow {
  const DueNow({required this.piasters, required this.duePiasters, required this.nextPiasters, this.nextAt});
  /// اللي بيتكتب في العنوان: اللي حل ميعاده + القسط الجاي.
  final int piasters;
  /// اللي حل ميعاده (متأخر أو مستحق النهارده) ولسه متدفعش.
  final int duePiasters;
  /// القسط الجاي اللي لسه قدامه (صفر لو مفيش).
  final int nextPiasters;
  final DateTime? nextAt;
  /// مفيش حاجة حل ميعادها، والرقم كله هو القسط الجاي.
  bool get onlyNext => duePiasters == 0 && nextPiasters > 0;
  bool get empty => piasters == 0;
}

/// يوم بس من غير ساعة: قسط مستحق النهارده يبقى مستحق، مش «جايّ».
DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

bool _arrived(DateTime dueAt, DateTime today) => !_dayOf(dueAt).isAfter(_dayOf(today));

/// تاريخ مكتوب زي اللي في الشاشة: 2027-01-15.
String dueDayText(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// من سطور الأقساط نفسها (نفس اللي في شاشة العميل، من /installments).
DueNow dueNowOfRows(Iterable<Map> rows, {DateTime? today}) {
  final now = today ?? DateTime.now();
  var due = 0;
  DateTime? nextAt;
  var nextMoney = 0;
  for (final r in rows) {
    if (r['paidAt'] != null) continue;
    final amount = (r['amountPiasters'] as num?)?.toInt() ?? 0;
    final at = DateTime.tryParse('${r['dueAt'] ?? ''}')?.toLocal();
    // قسط من غير تاريخ استحقاق: مستحق زي اللي حل ميعاده، مش بيتشال من الرقم
    if (at == null || _arrived(at, now)) {
      due += amount;
      continue;
    }
    if (nextAt == null || at.isBefore(nextAt)) { nextAt = at; nextMoney = amount; }
  }
  return DueNow(piasters: due + nextMoney, duePiasters: due, nextPiasters: nextMoney, nextAt: nextAt);
}

/// من ملخص كشف الحساب (`latePiasters` / `nextPiasters` / `nextDueAt`)، بنفس التعريف بالظبط.
/// «أقرب قسط جاي» في الكشف هو أول قسط غير مدفوع، فلو فيه متأخر هو نفسه المتأخر — ومابيتحسبش مرتين.
DueNow dueNowOfSummary(Map? s, {DateTime? today}) {
  final now = today ?? DateTime.now();
  final late = ((s?['latePiasters'] as num?) ?? 0).toInt();
  final nextAt = DateTime.tryParse('${s?['nextDueAt'] ?? ''}')?.toLocal();
  final nextMoney = ((s?['nextPiasters'] as num?) ?? 0).toInt();
  final ahead = nextAt != null && !_arrived(nextAt, now);
  return DueNow(piasters: late + (ahead ? nextMoney : 0), duePiasters: late,
    nextPiasters: ahead ? nextMoney : 0, nextAt: ahead ? nextAt : null);
}

/// السطر اللي تحت الرقم: بيقول الرقم ده إيه بالكلام، مش بصفر.
String dueNowCaption(DueNow d) {
  if (d.empty) return 'مفيش أقساط مستحقة';
  if (d.onlyNext) return 'مفيش متأخر — ده أقرب قسط يوم ${dueDayText(d.nextAt!)}';
  if (d.nextPiasters > 0) {
    // التاريخ في آخر السطر: لو دخل بين رقمين بيتلخبط في العرض العربي
    return 'منه ${fmtMoney(d.duePiasters)} حل ميعادها + قسط جاي بـ${fmtMoney(d.nextPiasters)} يوم ${dueDayText(d.nextAt!)}';
  }
  return 'كل الأقساط اللي حل ميعادها';
}
