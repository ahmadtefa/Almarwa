import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'money.dart';
import 'printing_pdf.dart';
import 'receipts.dart';
import 'screens/ui.dart';

/// نص الرسالة اللي بتتبعت مع الإيصال: نفس رقم الفاتورة وإجماليها اللي على الورق، وطرق الدفع اللي اتستخدمت.
String whatsappReceiptMessage(Map<String, dynamic> sale, String shopName) {
  final number = fmtInvNo(sale['number'] as int? ?? 0);
  final name = (sale['party'] as Map?)?['name'];
  final total = fmtMoney(sale['totalPiasters'] as int? ?? 0);
  final paid = <String>[
    if (((sale['cashPiasters'] as int?) ?? 0) > 0) 'نقدي ${fmtMoney(sale['cashPiasters'] as int)}',
    if (((sale['cardPiasters'] as int?) ?? 0) > 0) 'كارت ${fmtMoney(sale['cardPiasters'] as int)}',
    if (((sale['walletPiasters'] as int?) ?? 0) > 0) 'محفظة ${fmtMoney(sale['walletPiasters'] as int)}',
    if (((sale['instapayPiasters'] as int?) ?? 0) > 0) 'إنستاباي ${fmtMoney(sale['instapayPiasters'] as int)}',
    if (((sale['creditPiasters'] as int?) ?? 0) > 0) 'آجل ${fmtMoney(sale['creditPiasters'] as int)}',
  ];
  return 'أهلاً${name != null ? ' $name' : ''}، ده إيصال $shopName — فاتورة رقم $number بإجمالي $total جنيه'
      '${paid.isEmpty ? '' : ' (${paid.join(' + ')})'}. شكراً لتعاملكم معانا.';
}

/// إيصال واتساب: نفس الإيصال اللي بيتطبع بالظبط (نفس الأرقام ونفس طرق الدفع) بيتحفظ PDF،
/// وبعدين بنفتح محادثة العميل برسالة جاهزة، والمستخدم بيرفق الملف بضغطة.
///
/// مفيش API ولا حساب واتساب أعمال: واتساب مابيسمحش لبرنامج على الجهاز يبعت ملف لوحده،
/// فأقل حاجة صادقة إن الإيصال يتحفظ والرسالة تتفتح — والملف اللي بيتبعت هو نفسه اللي اتطبع.
Future<void> sendReceiptOnWhatsApp(BuildContext context,
    {required Map<String, dynamic> sale, required ShopInfo shop, String? phone, String? shopName}) async {
  final raw = (phone ?? (sale['party'] as Map?)?['phone'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '');
  if (raw.isEmpty) {
    toast(context, 'مفيش رقم تليفون للعميل على الفاتورة دي. اكتب الرقم في بطاقة العميل أو جنب الدفع.', error: true);
    return;
  }
  final intl = raw.startsWith('0') ? '2$raw' : raw;
  final msg = whatsappReceiptMessage(sale, shopName ?? shop.name);

  Uint8List bytes;
  try {
    // نفس دالة الطباعة: أي تغيير في الإيصال المطبوع بيظهر في المبعوت
    bytes = await buildReceiptPdf(receiptFromSale(sale, shop));
  } catch (_) {
    if (context.mounted) toast(context, 'تعذر تجهيز الإيصال كملف. جرّب تطبعه الأول، ولو الطباعة شغالة جرّب تاني.', error: true);
    return;
  }

  String? path;
  try {
    path = await FilePicker.platform.saveFile(dialogTitle: 'احفظ الإيصال عشان ترفقه في واتساب',
        fileName: 'receipt-${fmtInvNo(sale['number'] as int? ?? 0)}.pdf', bytes: kIsWeb ? bytes : null, type: FileType.custom, allowedExtensions: ['pdf']);
    if (path == null) return; // المستخدم لغى
    if (!kIsWeb) await File(path).writeAsBytes(bytes);
  } catch (_) {
    if (context.mounted) toast(context, 'تعذر حفظ ملف الإيصال. اختار مكان تاني (زي سطح المكتب) وجرّب تاني.', error: true);
    return;
  }

  final uri = Uri.parse('https://wa.me/$intl?text=${Uri.encodeComponent(msg)}');
  if (!context.mounted) return;
  await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
    scrollable: true,
    title: const Text('الإيصال جاهز للواتساب'),
    content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('١) الإيصال اتحفظ كملف PDF — نفس اللي بيتطبع بالظبط.'),
      const SizedBox(height: 6),
      SelectableText(path!, key: const Key('waReceiptPath'), style: const TextStyle(fontSize: 12.5)),
      const SizedBox(height: 10),
      const Text('٢) افتح واتساب العميل من الزرار، وارفق الملف من المكان اللي فوق (زرار المشبك 📎).'),
      const SizedBox(height: 6),
      const Text('الرسالة الجاهزة:', style: TextStyle(fontWeight: FontWeight.bold)),
      SelectableText(msg, key: const Key('waReceiptMessage'), style: const TextStyle(fontSize: 12.5)),
    ])),
    actions: [
      TextButton(key: const Key('waCopyPath'), onPressed: () async {
        await Clipboard.setData(ClipboardData(text: path!));
        if (ctx.mounted) toast(ctx, 'اتنسخ مسار الملف. الصقه في خانة الملفات في واتساب.');
      }, child: const Text('انسخ مسار الملف')),
      FilledButton(key: const Key('waOpenChat'), onPressed: () async {
        try {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        } catch (_) {
          if (ctx.mounted) toast(ctx, 'تعذر فتح واتساب. تأكد إن الرقم صح وإن واتساب متثبت على الجهاز.', error: true);
        }
      }, child: const Text('افتح واتساب')),
      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('تمام')),
    ],
  ));
}
