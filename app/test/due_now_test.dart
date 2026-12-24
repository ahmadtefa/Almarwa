import 'package:almarwa_lite/due_now.dart';
import 'package:flutter_test/flutter_test.dart';

/// «المستحق» على عميل التقسيط: اللي حل ميعاده + القسط الجاي. مش كل الباقي.
void main() {
  final today = DateTime(2026, 12, 25);

  Map row(int amount, DateTime? dueAt, {DateTime? paidAt}) =>
      {'amountPiasters': amount, 'dueAt': dueAt?.toIso8601String(), 'paidAt': paidAt?.toIso8601String()};

  test('حل ميعاده + القسط الجاي = المستحق، والباقي كله مش داخل فيه', () {
    final d = dueNowOfRows([
      row(50000, DateTime(2026, 11, 25)), // متأخر
      row(50000, DateTime(2027, 1, 25)), // لسه جاي
      row(50000, DateTime(2026, 10, 25), paidAt: DateTime(2026, 10, 20)), // اتدفع
      row(50000, DateTime(2027, 2, 25)), // لسه جاي كمان
    ], today: today);
    expect(d.duePiasters, 50000);
    expect(d.nextPiasters, 50000);
    expect(d.piasters, 100000); // مش 200000: الباقي كله ليه رقمه لوحده
    expect(d.nextAt, DateTime(2027, 1, 25));
    expect(d.onlyNext, isFalse);
    expect(dueNowCaption(d), contains('منه'));
    expect(dueNowCaption(d), contains('2027-01-25'));
  });

  test('مفيش متأخر: الرقم هو القسط الجاي، والكلام بيقول كده مش صفر', () {
    final d = dueNowOfRows([row(81249, DateTime(2027, 1, 10))], today: today);
    expect(d.piasters, 81249);
    expect(d.onlyNext, isTrue);
    expect(dueNowCaption(d), startsWith('مفيش متأخر'));
    expect(dueNowCaption(d), contains('2027-01-10'));
  });

  test('قسط مستحق النهارده بيبقى مستحق، مش «جايّ»', () {
    final d = dueNowOfRows([row(30000, DateTime(2026, 12, 25))], today: today);
    expect(d.duePiasters, 30000);
    expect(d.nextPiasters, 0);
    expect(dueNowCaption(d), 'كل الأقساط اللي حل ميعادها');
  });

  test('مفيش أي قسط مفتوح: صفر وكلام واضح', () {
    final d = dueNowOfRows([row(30000, DateTime(2026, 11, 25), paidAt: DateTime(2026, 11, 20))], today: today);
    expect(d.piasters, 0);
    expect(d.empty, isTrue);
    expect(dueNowCaption(d), 'مفيش أقساط مستحقة');
  });

  test('قسط من غير تاريخ استحقاق بيتحسب مستحق، مش بيتشال', () {
    final d = dueNowOfRows([row(10000, null)], today: today);
    expect(d.duePiasters, 10000);
    expect(d.piasters, 10000);
  });

  test('كشف الحساب: المتأخر + القسط الجاي، ومابيتحسبوش مرتين لما يكون الجاي هو نفسه المتأخر', () {
    final ahead = dueNowOfSummary({'latePiasters': 30000, 'nextPiasters': 70000, 'nextDueAt': DateTime(2027, 1, 5).toIso8601String()}, today: today);
    expect(ahead.piasters, 100000);
    expect(ahead.nextAt, DateTime(2027, 1, 5));

    // أول قسط غير مدفوع هو نفسه المتأخر: مايتحسبش مرتين
    final late = dueNowOfSummary({'latePiasters': 30000, 'nextPiasters': 30000, 'nextDueAt': DateTime(2026, 11, 5).toIso8601String()}, today: today);
    expect(late.piasters, 30000);
    expect(late.nextPiasters, 0);
  });

  test('الرقمين (السطور والملخص) بيتفقوا على نفس الحالة', () {
    final rows = dueNowOfRows([
      row(20000, DateTime(2026, 11, 25)),
      row(40000, DateTime(2027, 1, 25)),
      row(40000, DateTime(2027, 2, 25)),
    ], today: today);
    final summary = dueNowOfSummary({'latePiasters': 20000, 'nextPiasters': 40000, 'nextDueAt': DateTime(2027, 1, 25).toIso8601String()}, today: today);
    expect(rows.piasters, summary.piasters);
  });
}
