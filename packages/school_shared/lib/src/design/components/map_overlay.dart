import 'package:flutter/widgets.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

/// Wrap any widget that sits **on top of a `GoogleMap`** in this, or on the
/// web build it will never receive a tap.
///
/// Confirmed by inspecting the live DOM rather than assumed: on Flutter Web
/// a map renders as a platform view, and the scene comes out as three
/// layers — a `<canvas>` below it with `pointer-events: none`, the
/// `<flt-platform-view-slot>` itself with `pointer-events: auto`, and a
/// second `<canvas>` above it, also `pointer-events: none`. Flutter content
/// drawn over the map lands on that top canvas, so the browser — which
/// routes by CSS, not by Flutter's widget tree — hands every click in the
/// map's rectangle to the platform view underneath. No amount of Z-order,
/// [HitTestBehavior.opaque] or forcing the layer to actually paint changes
/// that, which is why earlier attempts at this only appeared to work: a tap
/// "landed" whenever Google's own map happened to ignore it.
///
/// [PointerInterceptor] is the Flutter team's own fix for exactly this: it
/// inserts a real DOM element with `pointer-events: auto` over the region,
/// so the browser gives the event to Flutter, which then hit-tests normally
/// and delivers it to whatever widget is actually on top. On Android and
/// iOS it is an ordinary pass-through, so the same widget tree behaves
/// identically on mobile.
class MapOverlay extends StatelessWidget {
  const MapOverlay({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => PointerInterceptor(child: child);
}
