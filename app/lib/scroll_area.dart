import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Lets the mouse and the touchpad drag-scroll like a finger (Windows/web default is wheel only).
class AllDragScroll extends MaterialScrollBehavior {
  const AllDragScroll();
  @override
  Set<PointerDeviceKind> get dragDevices => {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad, PointerDeviceKind.stylus};
}

/// Gives a screen at least [minW] x [minH]. In a smaller window the screen keeps its size and the user scrolls
/// (both directions, with visible bars) instead of seeing it cut off.
class MinSizeScroll extends StatefulWidget {
  const MinSizeScroll({super.key, required this.child, this.minW = 900, this.minH = 560});
  final Widget child;
  final double minW, minH;
  @override
  State<MinSizeScroll> createState() => _MinSizeScrollState();
}

class _MinSizeScrollState extends State<MinSizeScroll> {
  final h = ScrollController(), v = ScrollController();
  @override
  void dispose() { h.dispose(); v.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth < 700 ? c.maxWidth : math.max(c.maxWidth, widget.minW), ht = math.max(c.maxHeight, widget.minH);
        if (w <= c.maxWidth && ht <= c.maxHeight) return widget.child; // fits: no wrapper, nothing changes
        return Scrollbar(
          controller: h, thumbVisibility: true, notificationPredicate: (n) => n.depth == 0,
          child: Scrollbar(
            controller: v, thumbVisibility: true, notificationPredicate: (n) => n.depth == 1,
            child: SingleChildScrollView(controller: h, scrollDirection: Axis.horizontal, child: SingleChildScrollView(controller: v, child: SizedBox(width: w, height: ht, child: widget.child))),
          ),
        );
      });
}

/// A wide table or row: scrolls sideways with a visible bar, and with the mouse.
class HScroll extends StatefulWidget {
  const HScroll({super.key, required this.child});
  final Widget child;
  @override
  State<HScroll> createState() => _HScrollState();
}

class _HScrollState extends State<HScroll> {
  final c = ScrollController();
  @override
  void dispose() { c.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scrollbar(controller: c, thumbVisibility: true, child: SingleChildScrollView(controller: c, scrollDirection: Axis.horizontal, padding: const EdgeInsets.only(bottom: 14), child: widget.child));
}
