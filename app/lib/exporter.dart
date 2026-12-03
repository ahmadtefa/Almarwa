import 'dart:convert';
import 'dart:io' show File;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'screens/ui.dart';

/// حفظ ملفات CSV / Excel / PDF من أي قايمة أو تقرير في البرنامج.
/// طريقة حفظ واحدة، ورسالة خطأ واحدة بتقول إيه اللي حصل وإزاي يتصلّح.

/// CSV بترميز يفهمه الإكسل العربي (BOM)، مع سطر الإجمالي أول الجدول وآخره.
String csvOfRows(List<String> headers, List<List<String>> rows, {List<String>? totals}) {
  String q(String v) => '"${v.replaceAll('"', '""')}"';
  final lines = [headers.map(q).join(','), if (totals != null) totals.map(q).join(','), for (final r in rows) r.map(q).join(','), if (totals != null) totals.map(q).join(',')];
  return '\uFEFF${lines.join('\r\n')}\r\n';
}

String _colLetter(int i) {
  var s = '';
  i++;
  while (i > 0) {
    s = '${String.fromCharCode(65 + (i - 1) % 26)}$s';
    i = (i - 1) ~/ 26;
  }
  return s;
}

String _xml(String v) => v.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

/// ملف إكسل حقيقي (.xlsx مش CSV متسمّي غلط): ترويسة عريضة، سطر الإجمالي فوق، وورقة RTL.
Uint8List buildXlsx({required String sheetName, required List<String> headers, required List<List<String>> rows, List<String>? totals}) {
  String cell(String v, int col, int row, {bool bold = false}) {
    final ref = '${_colLetter(col)}$row';
    final s = bold ? ' s="1"' : '';
    // رقم حقيقي في الخلية عشان الإكسل يقدر يجمعه؛ اللي بيبدأ بصفر (تليفونات) يفضل نص
    if (v.isNotEmpty && !v.startsWith('0') && double.tryParse(v) != null) return '<c r="$ref"$s><v>$v</v></c>';
    return '<c r="$ref" t="inlineStr"$s><is><t xml:space="preserve">${_xml(v)}</t></is></c>';
  }

  String rowXml(List<String> r, int idx, {bool bold = false}) => '<row r="$idx">${[for (var i = 0; i < r.length; i++) cell(r[i], i, idx, bold: bold)].join()}</row>';

  final all = <List<String>>[headers, if (totals != null) totals, ...rows, if (totals != null) totals];
  final body = [for (var i = 0; i < all.length; i++) rowXml(all[i], i + 1, bold: i == 0 || (totals != null && i == 1))].join();

  final sheet = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<sheetViews><sheetView workbookViewId="0" rightToLeft="1"/></sheetViews>'
      '<sheetData>$body</sheetData></worksheet>';
  final workbook = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<sheets><sheet name="${_xml(sheetName.length > 31 ? sheetName.substring(0, 31) : sheetName)}" sheetId="1" r:id="rId1"/></sheets></workbook>';
  const contentTypes = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
      '</Types>';
  const rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '</Relationships>';
  const workbookRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '</Relationships>';
  const styles = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts>'
      '<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>'
      '<borders count="1"><border/></borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs>'
      '</styleSheet>';

  final a = Archive();
  void add(String name, String content) {
    final b = utf8.encode(content);
    a.addFile(ArchiveFile(name, b.length, b));
  }

  add('[Content_Types].xml', contentTypes);
  add('_rels/.rels', rels);
  add('xl/workbook.xml', workbook);
  add('xl/_rels/workbook.xml.rels', workbookRels);
  add('xl/styles.xml', styles);
  add('xl/worksheets/sheet1.xml', sheet);
  return Uint8List.fromList(ZipEncoder().encode(a));
}

/// الحفظ نفسه: نجاح يرجّع true، إلغاء يرجّع false من غير رسالة، وفشل يقول جرّب إيه.
Future<bool> saveExportFile(BuildContext context, {required String title, required String fileName, required List<int> bytes, required String ext, String saved = 'اتحفظ الملف.'}) async {
  try {
    final b = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    final path = await FilePicker.platform.saveFile(dialogTitle: title, fileName: fileName, bytes: kIsWeb ? b : null, type: FileType.custom, allowedExtensions: [ext]);
    if (path == null) return false;
    if (!kIsWeb) await File(path).writeAsBytes(b);
    if (context.mounted) toast(context, saved);
    return true;
  } catch (_) {
    if (context.mounted) toast(context, 'تعذر حفظ الملف. اختار مكان تاني وجرّب تاني.', error: true);
    return false;
  }
}
