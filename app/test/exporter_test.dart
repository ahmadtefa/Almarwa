import 'dart:convert';

import 'package:almarwa_lite/exporter.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('csvOfRows: BOM, quoting, totals first and last', () {
    final csv = csvOfRows(['الاسم', 'السعر'], [['شاي "ممتاز"', '25.00']], totals: ['الإجمالي', '25.00']);
    expect(csv.startsWith('\uFEFF'), isTrue);
    final lines = csv.substring(1).split('\r\n'); // skip the BOM
    expect(lines[0], '"الاسم","السعر"');
    expect(lines[1], '"الإجمالي","25.00"');
    expect(lines[2], '"شاي ""ممتاز""","25.00"');
    expect(lines[3], '"الإجمالي","25.00"');
  });

  test('buildXlsx: a real zip with an RTL sheet, bold header, numbers as numbers', () {
    final bytes = buildXlsx(sheetName: 'الأصناف', headers: ['الاسم', 'السعر'], rows: [
      ['شاي & قهوة', '25.50'],
      ['تليفون 01154688668', '01154688668'],
    ], totals: ['الإجمالي', '25.50']);
    final zip = ZipDecoder().decodeBytes(bytes);
    String part(String n) => utf8.decode(zip.files.firstWhere((f) => f.name == n).content as List<int>);
    final sheet = part('xl/worksheets/sheet1.xml');
    expect(part('[Content_Types].xml'), contains('spreadsheetml.sheet.main'));
    expect(part('xl/workbook.xml'), contains('name="الأصناف"'));
    expect(sheet, contains('rightToLeft="1"'));
    // الترويسة وسطر الإجمالي فوق بعضهم قبل الصفوف
    expect(sheet.indexOf('الاسم'), lessThan(sheet.indexOf('الإجمالي')));
    expect(sheet.indexOf('الإجمالي'), lessThan(sheet.indexOf('شاي')));
    // إسكيب XML
    expect(sheet, contains('شاي &amp; قهوة'));
    // الأرقام تتخزن أرقام، والتليفون اللي بيبدأ بصفر يفضل نص
    expect(sheet, contains('<v>25.50</v>'));
    expect(sheet, contains('<t xml:space="preserve">01154688668</t>'));
    // سطر إجمالي تاني في الآخر
    expect('الإجمالي'.allMatches(sheet).length, 2);
  });
}
