import 'package:flutter/material.dart';

/// Password box with an eye button to show/hide what was typed.
class PassField extends StatefulWidget {
  const PassField({super.key, required this.controller, required this.label, this.onSubmitted, this.eyeKey});
  final TextEditingController controller;
  final String label;
  final ValueChanged<String>? onSubmitted;
  final Key? eyeKey;

  @override
  State<PassField> createState() => _PassFieldState();
}

class _PassFieldState extends State<PassField> {
  bool hide = true;

  @override
  Widget build(BuildContext context) => TextField(
        controller: widget.controller,
        obscureText: hide,
        onSubmitted: widget.onSubmitted,
        decoration: InputDecoration(
          labelText: widget.label,
          suffixIcon: IconButton(
            key: widget.eyeKey,
            tooltip: hide ? 'إظهار كلمة المرور' : 'إخفاء كلمة المرور',
            icon: Icon(hide ? Icons.visibility : Icons.visibility_off),
            onPressed: () => setState(() => hide = !hide),
          ),
        ),
      );
}
