import 'package:flutter/material.dart';
import 'package:school_shared/school_shared.dart';

import '../driver_tokens.dart';

/// A single number the driver reads rather than computes — "6 of 8 aboard",
/// "2 left".
///
/// The number is the largest thing in the tile on purpose: mid-route the
/// driver is checking a count, not reading a sentence. The count animates
/// between values so a change that happens while they are looking away is
/// still noticed when they look back, and lands instantly under
/// reduced motion.
class DriverMetric extends StatelessWidget {
  const DriverMetric({
    super.key,
    required this.value,
    required this.label,
    this.total,
    this.tone,
    this.icon,
  });

  final int value;

  /// Rendered as "value / total" when present.
  final int? total;

  final String label;
  final Color? tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final color = tone ?? colors.textPrimary;
    final motion = DriverMotion.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 18, color: color),
              const SizedBox(width: AppSpacing.xs + 2),
            ],
            // Digits stay LTR inside an Arabic layout — a count reads the
            // same way in every language (MASTER.md §13).
            //
            // One `Directionality` around the *whole* count, not one per
            // part: two separate LTR islands are still laid out by the
            // surrounding RTL row from right to left, which rendered
            // "1 / 8" on screen as "/ 8 1".
            Directionality(
              textDirection: TextDirection.ltr,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                mainAxisSize: MainAxisSize.min,
                children: [
                  TweenAnimationBuilder<double>(
                    tween: Tween(
                      begin: value.toDouble(),
                      end: value.toDouble(),
                    ),
                    duration: motion(DriverDurations.progress),
                    curve: motion.curve,
                    builder: (context, animated, _) => Text(
                      animated.round().toString(),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w800,
                        height: 1,
                      ),
                    ),
                  ),
                  if (total != null)
                    Text(
                      ' / $total',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colors.textMuted,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(color: colors.textMuted),
        ),
      ],
    );
  }
}
