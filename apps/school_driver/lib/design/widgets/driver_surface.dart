import 'package:flutter/material.dart';
import 'package:school_shared/school_shared.dart';

import '../driver_tokens.dart';

/// The one card surface this app uses.
///
/// Replaces the mix of raw `Card`, `Container(decoration:)` and
/// `DecoratedBox` the screens previously each rolled themselves, so
/// elevation, radius and border are decided once. An [accent] draws a
/// left/leading edge in that colour — the way this app marks "this one is
/// different" without resorting to a second card style.
class DriverSurface extends StatelessWidget {
  const DriverSurface({
    super.key,
    required this.child,
    this.accent,
    this.padding = const EdgeInsets.all(AppSpacing.lg),
    this.onTap,
    this.elevated = false,
    this.margin,
  });

  final Widget child;

  /// Painted as a 4dp leading edge and a faint wash. Null means an ordinary
  /// surface with a plain border.
  final Color? accent;

  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  /// Lifts the card off the page. Reserved for the one card on a screen
  /// that the driver is meant to act on.
  final bool elevated;

  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final accent = this.accent;
    final radius = BorderRadius.circular(AppRadius.lg);

    return Container(
      margin: margin,
      decoration: BoxDecoration(
        color: accent == null
            ? colors.surface
            : Color.alphaBlend(accent.withValues(alpha: 0.05), colors.surface),
        borderRadius: radius,
        // Uniform on purpose. `BoxDecoration` cannot paint a border whose
        // sides differ *and* a `borderRadius`: it throws mid-paint, which
        // aborts `RenderDecoratedBox.paint` and takes the card's children
        // down with it — a correctly sized, completely empty card. The
        // accent edge is therefore a child (below), not a fat border side.
        border: Border.all(
          color: accent == null
              ? colors.border
              : accent.withValues(alpha: 0.45),
          width: accent == null ? 1 : 1.5,
        ),
        boxShadow: elevated ? AppShadows.level1(colors.textPrimary) : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          // A `Stack` rather than a `Row` with `CrossAxisAlignment.stretch`:
          // the stretch asks for an infinite height inside a scrolling list
          // and throws, whereas a positioned strip takes the height the
          // content has already decided.
          child: Stack(
            children: [
              Padding(
                padding: accent == null
                    ? padding
                    : padding.add(
                        const EdgeInsetsDirectional.only(start: AppSpacing.xs),
                      ),
                child: child,
              ),
              if (accent != null)
                PositionedDirectional(
                  start: 0,
                  top: 0,
                  bottom: 0,
                  width: 4,
                  // Rounded on the outer side so the strip follows the
                  // card's own corner instead of cutting across it.
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadiusDirectional.horizontal(
                        start: Radius.circular(AppRadius.lg),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A dense, non-tappable variant used for read-only detail blocks inside a
/// card — a slightly recessed panel rather than a second nested card.
class DriverPanel extends StatelessWidget {
  const DriverPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.md),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: colors.border),
      ),
      child: child,
    );
  }
}

/// A large, unmistakable leading tile — the identity square on a trip card
/// or the icon on a status header. Sized to [DriverSizes.avatar] so every
/// card in the app lines its content up on the same left edge.
class DriverIconTile extends StatelessWidget {
  const DriverIconTile({
    super.key,
    required this.icon,
    required this.color,
    this.size = DriverSizes.avatar,
  });

  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      alignment: Alignment.center,
      child: Icon(icon, color: color, size: size * 0.5),
    );
  }
}
