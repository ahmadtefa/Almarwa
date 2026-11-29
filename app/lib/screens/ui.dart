import 'package:flutter/material.dart';
import '../api.dart';

void toast(BuildContext c, String m, {bool error = false}) {
  ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m), backgroundColor: error ? Colors.red.shade700 : null, duration: Duration(seconds: error ? 6 : 3)));
}

/// Runs an API call; shows the server's fix-it message on failure.
Future<T?> guard<T>(BuildContext c, Future<T> Function() f) async {
  try {
    return await f();
  } on ApiError catch (e) {
    if (c.mounted) toast(c, e.message, error: true);
    return null;
  }
}

Future<String?> ask(BuildContext c, String title, {String label = '', String? initial, bool number = false}) {
  final t = TextEditingController(text: initial);
  return showDialog<String>(
    context: c,
    builder: (_) => AlertDialog(
      title: Text(title),
      content: TextField(controller: t, autofocus: true, keyboardType: number ? TextInputType.number : null, decoration: InputDecoration(labelText: label), onSubmitted: (v) => Navigator.pop(c, v)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(c, t.text), child: const Text('تم')),
      ],
    ),
  );
}
