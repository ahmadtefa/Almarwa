import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import 'ui.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, required this.api});
  final Api api;
  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  Map<String, dynamic>? daily, value;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    final a = await guard(context, () => widget.api.get('/reports/daily'));
    final b = await guard(context, () => widget.api.get('/reports/stock-value'));
    if (mounted) setState(() { daily = a as Map<String, dynamic>?; value = b as Map<String, dynamic>?; });
  }
  @override
  Widget build(BuildContext context) {
    if (daily == null) return const Center(child: CircularProgressIndicator());
    return ListView(padding: const EdgeInsets.all(16), children: [
      ListTile(title: const Text('مبيعات اليوم'), trailing: Text(fmtMoney(daily!['totalPiasters']))),
      ListTile(title: const Text('عدد الفواتير'), trailing: Text('${daily!['count']}')),
      ListTile(title: const Text('نقدي'), trailing: Text(fmtMoney(daily!['cashPiasters']))),
      ListTile(title: const Text('كارت'), trailing: Text(fmtMoney(daily!['cardPiasters']))),
      ListTile(title: const Text('الربح التقديري'), trailing: Text(fmtMoney(daily!['profitEstimatePiasters']))),
      if (value != null) ListTile(title: const Text('قيمة المخزن بالتكلفة'), trailing: Text(fmtMoney(value!['stockValueAtCostPiasters']))),
    ]);
  }
}
