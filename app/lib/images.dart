import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'api.dart';

/// Decodes a picked image and returns a PNG of [side] x [side] (centre crop) or, when not square, at most [side] wide.
/// Small files keep the app fast: avatars 160 px, product pictures 160 px, logo 384 px.
Future<Uint8List> shrinkImage(Uint8List bytes, {int side = 160, bool square = true}) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final src = (await codec.getNextFrame()).image;
  try {
    final w = src.width.toDouble(), h = src.height.toDouble();
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    late int ow, oh;
    if (square) {
      ow = oh = side;
      final m = w < h ? w : h;
      c.drawImageRect(src, Rect.fromLTWH((w - m) / 2, (h - m) / 2, m, m), Rect.fromLTWH(0, 0, side.toDouble(), side.toDouble()), Paint()..filterQuality = FilterQuality.medium);
    } else {
      final k = w > side ? side / w : 1.0;
      ow = (w * k).round().clamp(1, 100000);
      oh = (h * k).round().clamp(1, 100000);
      c.drawImageRect(src, Rect.fromLTWH(0, 0, w, h), Rect.fromLTWH(0, 0, ow.toDouble(), oh.toDouble()), Paint()..filterQuality = FilterQuality.medium);
    }
    final out = await rec.endRecording().toImage(ow, oh);
    final data = await out.toByteData(format: ui.ImageByteFormat.png);
    out.dispose();
    return data!.buffer.asUint8List();
  } finally {
    src.dispose();
  }
}

/// Lets the user pick a PNG/JPG; null when cancelled.
Future<Uint8List?> pickImageBytes() async {
  final f = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['png', 'jpg', 'jpeg'], withData: true);
  return f?.files.firstOrNull?.bytes;
}

/// Product pictures, fetched once per version and kept in memory (the item list only carries `imageV`).
class ItemImages {
  final Map<int, (int, Uint8List)> _c = {};
  final Map<int, Future<Uint8List?>> _pending = {};

  void clear() { _c.clear(); _pending.clear(); }

  void forget(int id) { _c.remove(id); _pending.remove(id); }

  Future<Uint8List?> load(Api api, int id, int? v) {
    if (v == null) return Future.value(null);
    final hit = _c[id];
    if (hit != null && hit.$1 == v) return Future.value(hit.$2);
    return _pending[id] ??= () async {
      try {
        final r = await api.get('/items/$id/image');
        final d = r['data'] as String?;
        if (d == null) return null;
        final b = base64Decode(d);
        _c[id] = (v, b);
        return b;
      } catch (_) {
        return null;
      } finally {
        _pending.remove(id);
      }
    }();
  }
}

/// Square thumbnail of a product; an icon when it has no picture.
class ItemThumb extends StatelessWidget {
  const ItemThumb({super.key, required this.api, required this.itemId, required this.version, this.size = 44});
  final Api api;
  final int itemId;
  final int? version;
  final double size;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final box = Container(width: size, height: size, decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(8)), child: Icon(Icons.inventory_2_outlined, size: size * 0.5, color: cs.onPrimaryContainer));
    if (version == null) return box;
    return FutureBuilder<Uint8List?>(
      future: api.images.load(api, itemId, version),
      builder: (_, s) => s.data == null ? box : ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(s.data!, width: size, height: size, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => box)),
    );
  }
}
