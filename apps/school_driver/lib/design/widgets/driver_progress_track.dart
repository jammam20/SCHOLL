import 'package:flutter/material.dart';
import 'package:school_shared/school_shared.dart';

import '../driver_tokens.dart';

/// How far through today's run the bus is, as one continuous bar.
///
/// A count ("3 of 8") tells the driver a number; this tells them a shape —
/// how much is left — which is the thing they actually plan around. The
/// fill animates to each new value so completing a stop is visible as
/// motion rather than only as a different number.
class DriverProgressTrack extends StatelessWidget {
  const DriverProgressTrack({
    super.key,
    required this.completed,
    required this.total,
    this.tone,
    this.height = 10,
  });

  final int completed;
  final int total;
  final Color? tone;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final color = tone ?? colors.info;
    final motion = DriverMotion.of(context);
    final fraction = total <= 0 ? 0.0 : (completed / total).clamp(0.0, 1.0);

    return Semantics(
      // Spoken as a proportion rather than a bare bar, so a screen reader
      // conveys the same thing the shape does.
      value: '$completed / $total',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: fraction),
          duration: motion(DriverDurations.progress),
          curve: motion.curve,
          builder: (context, animated, _) => LinearProgressIndicator(
            value: animated,
            minHeight: height,
            backgroundColor: colors.border,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ),
    );
  }
}
