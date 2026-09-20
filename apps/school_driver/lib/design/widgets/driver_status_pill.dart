import 'package:flutter/material.dart';
import 'package:school_shared/school_shared.dart';

import '../driver_tokens.dart';

/// Status as icon **and** colour **and** word, at a size that survives a
/// glance from arm's length.
///
/// The shared [StatusBadge] is a dot and a caption — right for a dense
/// admin table, too quiet for a driver checking a phone in a wing mirror's
/// worth of attention. This adds a glyph, because colour alone fails for a
/// colour-blind driver and in direct sunlight.
class DriverStatusPill extends StatelessWidget {
  const DriverStatusPill({
    super.key,
    required this.label,
    required this.tone,
    this.icon,
    this.compact = false,
  });

  final String label;
  final StatusTone tone;
  final IconData? icon;

  /// Drops the label, keeping icon + colour. Only for rows where the word
  /// is already written immediately beside the pill.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final theme = Theme.of(context);
    final color = toneColor(colors, tone);
    final glyph = icon ?? _defaultIcon(tone);

    return Semantics(
      label: label,
      // The compact form drops the visible text, so the label has to live
      // on the wrapper; excluding the subtree keeps the full form from
      // announcing the same word twice.
      excludeSemantics: true,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? AppSpacing.sm : AppSpacing.md,
          vertical: AppSpacing.xs + 2,
        ),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(glyph, size: DriverSizes.statusIcon, color: color),
            if (!compact) ...[
              const SizedBox(width: AppSpacing.xs + 2),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static IconData _defaultIcon(StatusTone tone) => switch (tone) {
    StatusTone.success => Icons.check_circle_rounded,
    StatusTone.warning => Icons.schedule_rounded,
    StatusTone.error => Icons.error_rounded,
    StatusTone.info => Icons.directions_bus_filled_rounded,
    StatusTone.emergency => Icons.warning_amber_rounded,
    StatusTone.neutral => Icons.remove_circle_outline_rounded,
  };
}
