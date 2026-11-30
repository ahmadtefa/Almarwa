import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'api.dart';

/// The shop's own logo and name (chosen in Settings). Shows [fallback] until the shop has set either.
/// Works before login too (the login screen), and refreshes after Settings are saved.
class ShopBrand extends StatefulWidget {
  const ShopBrand({super.key, required this.api, this.logoHeight = 40, this.nameStyle, this.vertical = false, this.fallback = const SizedBox.shrink(), this.showName = true});
  final Api api;
  final double logoHeight;
  final TextStyle? nameStyle;
  final bool vertical, showName;
  final Widget fallback;
  @override
  State<ShopBrand> createState() => _ShopBrandState();
}

class _ShopBrandState extends State<ShopBrand> {
  String? name, logo;
  bool loaded = false;
  Timer? _retry;
  int _tries = 0;

  @override
  void initState() { super.initState(); widget.api.dataVersion.addListener(_load); _load(); }
  @override
  void dispose() { _retry?.cancel(); widget.api.dataVersion.removeListener(_load); super.dispose(); }

  Future<void> _load() async {
    try {
      final r = await widget.api.get('/settings/brand');
      if (r is Map && mounted) setState(() { name = '${r['shopName'] ?? ''}'.trim(); logo = r['logo'] as String?; loaded = true; });
    } catch (_) {
      // server still starting (login screen): try again a few times, quietly
      if (mounted && _tries++ < 12) { _retry?.cancel(); _retry = Timer(const Duration(seconds: 4), _load); }
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasName = widget.showName && name != null && name!.isNotEmpty && name != 'المحل';
    Uint8List? bytes;
    if (logo != null) { try { bytes = base64Decode(logo!); } catch (_) {} }
    if (!loaded || (bytes == null && !hasName)) return widget.fallback;
    final img = bytes == null ? null : Image.memory(bytes, height: widget.logoHeight, gaplessPlayback: true, errorBuilder: (_, __, ___) => const SizedBox.shrink());
    final txt = hasName ? Text(name!, key: const Key('brandName'), style: widget.nameStyle ?? const TextStyle(fontWeight: FontWeight.w700, fontSize: 16), overflow: TextOverflow.ellipsis, textAlign: TextAlign.center) : null;
    if (widget.vertical) return Column(mainAxisSize: MainAxisSize.min, children: [if (img != null) img, if (img != null && txt != null) const SizedBox(height: 8), if (txt != null) txt]);
    return Row(mainAxisSize: MainAxisSize.min, children: [if (img != null) img, if (img != null && txt != null) const SizedBox(width: 10), if (txt != null) Flexible(child: txt)]);
  }
}
