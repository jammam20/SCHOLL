import 'package:flutter/material.dart';
import 'package:school_shared/school_shared.dart';

import '../driver_tokens.dart';
import 'driver_primary_action.dart';

/// How loudly an alert should speak. This is the whole point of the widget:
/// a live emergency and "GPS reconnected" must not look alike, and the old
/// screens drew both as the same tinted strip.
enum DriverAlertLevel {
  /// Safety-critical and happening now. Filled, not tinted.
  critical,

  /// Something is degraded and the driver may need to act.
  warning,

  /// Context, not a problem.
  info,
}

/// A single, unmissable strip for the state the driver has to know about
/// before anything else on the screen — an active emergency, a dead GPS, a
/// trip that cannot be completed yet.
///
/// A [DriverAlertLevel.critical] banner is filled with the emergency colour
/// rather than tinted with it, so it cannot be mistaken for one of the
/// ordinary tinted cards around it even in bright sun with a quick glance.
class DriverAlertBanner extends StatelessWidget {
  const DriverAlertBanner({
    super.key,
    required this.level,
    required this.title,
    this.message,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.actionLoading = false,
  });

  final DriverAlertLevel level;
  final String title;
  final String? message;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool actionLoading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final accent = switch (level) {
      DriverAlertLevel.critical => colors.emergency,
      DriverAlertLevel.warning => colors.warning,
      DriverAlertLevel.info => colors.info,
    };
    final filled = level == DriverAlertLevel.critical;
    final foreground = filled ? driverForegroundOn(accent) : colors.textPrimary;
    final glyph =
        icon ??
        switch (level) {
          DriverAlertLevel.critical => Icons.warning_amber_rounded,
          DriverAlertLevel.warning => Icons.error_outline_rounded,
          DriverAlertLevel.info => Icons.info_outline_rounded,
        };

    return Semantics(
      liveRegion: level == DriverAlertLevel.critical,
      container: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.lg),
        decoration: BoxDecoration(
          color: filled ? accent : accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(
            color: filled ? accent : accent.withValues(alpha: 0.4),
            width: 1.5,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(glyph, color: filled ? foreground : accent, size: 26),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: foreground,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (message != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          message!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: filled
                                ? foreground.withValues(alpha: 0.92)
                                : colors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: AppSpacing.md),
              // On a filled banner the action has to read against the fill,
              // so it becomes a light-on-dark outline rather than the
              // ordinary secondary style.
              filled
                  ? SizedBox(
                      width: double.infinity,
                      height: DriverSizes.tapTarget,
                      child: OutlinedButton(
                        onPressed: actionLoading ? null : onAction,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: foreground,
                          side: BorderSide(color: foreground, width: 2),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppRadius.md),
                          ),
                        ),
                        child: actionLoading
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: foreground,
                                ),
                              )
                            : Text(
                                actionLabel!,
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  color: foreground,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                      ),
                    )
                  : DriverSecondaryAction(
                      label: actionLabel!,
                      tone: accent,
                      loading: actionLoading,
                      onPressed: onAction,
                    ),
            ],
          ],
        ),
      ),
    );
  }
}
