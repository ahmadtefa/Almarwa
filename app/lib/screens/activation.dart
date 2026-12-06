import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../license_banner.dart';
import 'ui.dart';

/// Offline activation: the owner sends the device code to the vendor and types back the activation code.
class ActivationScreen extends StatefulWidget {
  const ActivationScreen({super.key, required this.api, required this.status, required this.onActivated, this.onSkip, this.skipLabel});
  final Api api;
  final Map<String, dynamic> status;
  final VoidCallback onActivated;
  final VoidCallback? onSkip; // back to the shop while the trial still runs, or after it ended
  final String? skipLabel;    // «كمّل التجربة» inside the trial, «رجوع» once it is over
  @override
  State<ActivationScreen> createState() => _ActivationScreenState();
}

class _ActivationScreenState extends State<ActivationScreen> {
  final code = TextEditingController();
  bool busy = false;
  String? request;

  @override
  void initState() {
    super.initState();
    if (widget.api.role == 'OWNER') {
      widget.api.get('/license/request').then((r) { if (mounted) setState(() => request = r['requestCode']); }).catchError((_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final expired = widget.status['mode'] == 'expired';
    final endDate = licenseEndDate(widget.status);
    final owner = widget.api.role == 'OWNER';
    return Scaffold(
      appBar: AppBar(title: const Text('تفعيل المروه لايت')),
      // a small window (or a big text size) must scroll, not overflow: the owner may be
      // reading the machine code off a 1366x768 till
      body: Center(
        child: SingleChildScrollView(
          child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(expired ? 'انتهت فترة التجربة أو الترخيص' : 'نسخة تجريبية: فاضل ${widget.status['daysLeft']} يوم',
                  key: const Key('actTitle'), style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
              if (endDate.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(expired ? 'التجربة انتهت في $endDate' : 'التجربة بتنتهي في $endDate',
                    key: const Key('actEndDate'), style: Theme.of(context).textTheme.bodyMedium, textAlign: TextAlign.center),
              ],
              const SizedBox(height: 8),
              if (expired) const Text('بياناتك محفوظة وتقدر تشوفها، لكن البيع والتعديل متوقفين لحد التفعيل.', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              const Text('1) ابعت كود الطلب ده للمورّد (واتساب مثلاً):'),
              SelectableText('${widget.status['machineId']}', key: const Key('machineId'), style: Theme.of(context).textTheme.titleMedium),
              if (request != null) ...[
                const SizedBox(height: 4),
                SelectableText(request!, key: const Key('requestCode'), style: const TextStyle(fontSize: 11)),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: request!));
                      if (context.mounted) toast(context, 'اتنسخ كود الطلب.');
                    },
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('نسخ كود الطلب'),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              const Text('2) الصق كود التفعيل اللي هيرجعلك (يبدأ بـ ALM1.):'),
              if (owner) ...[
                TextField(key: const Key('actCode'), controller: code, maxLines: 3, decoration: const InputDecoration(border: OutlineInputBorder())),
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('actBtn'),
                  onPressed: busy ? null : () async {
                    setState(() => busy = true);
                    final r = await guard(context, () => widget.api.post('/license/activate', {'code': code.text.trim()}));
                    if (mounted) setState(() => busy = false);
                    if (r != null) widget.onActivated();
                  },
                  child: const Text('تفعيل'),
                ),
              ] else
                const Text('التفعيل من صاحب المحل فقط. اطلب منه يدخل ويفعّل البرنامج.', key: Key('actNotOwner')),
              if (widget.onSkip != null) TextButton(key: const Key('actSkip'), onPressed: widget.onSkip, child: Text(widget.skipLabel ?? 'كمّل التجربة')),
            ]),
          ),
          ),
        ),
      ),
    );
  }
}
