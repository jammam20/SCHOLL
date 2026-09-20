import 'package:flutter/material.dart';
import 'package:school_shared/school_shared.dart';

import '../driver_tokens.dart';

/// The one action a screen exists to make easy — "Start trip", "Complete",
/// "Resume".
///
/// Deliberately not `AppButton.primary`: that button is sized for screens
/// people use sitting down. This is [DriverSizes.primaryAction] tall, full
/// width, with the label at body size rather than caption size, because the
/// driver taps it while the bus is moving. There is never more than one on
/// screen — anything secondary uses [DriverSecondaryAction], which is
/// visibly a different weight rather than the same button in another
/// colour.
class DriverPrimaryAction extends StatelessWidget {
  const DriverPrimaryAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.tone,
    this.subtitle,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;

  /// Overrides the brand colour — used for a destructive-but-primary step
  /// such as completing under an emergency.
  final Color? tone;

  /// One short line under the label, for the rare action whose consequence
  /// is not obvious from its verb alone.
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final enabled = onPressed != null && !loading;
    final background = tone ?? theme.colorScheme.primary;
    final foreground = driverForegroundOn(
      enabled ? background : colors.disabled,
    );

    return Semantics(
      button: true,
      enabled: enabled,
      label: subtitle == null ? label : '$label. $subtitle',
      // Without this the wrapper's label and the child `Text`'s own label
      // both reach the node and a screen reader says the label twice — and
      // with a subtitle, out of order.
      excludeSemantics: true,
      child: SizedBox(
        width: double.infinity,
        height: DriverSizes.primaryAction,
        child: Material(
          color: enabled ? background : colors.disabled,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: InkWell(
            onTap: enabled ? onPressed : null,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            child: Center(
              child: loading
                  ? SizedBox(
                      width: 26,
                      height: 26,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.8,
                        color: foreground,
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (icon != null) ...[
                            Icon(icon, color: foreground, size: 26),
                            const SizedBox(width: AppSpacing.md),
                          ],
                          Flexible(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    color: foreground,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                if (subtitle != null)
                                  Text(
                                    subtitle!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: foreground.withValues(alpha: 0.85),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Everything that is not the screen's main step. Same height floor as any
/// other driver control ([DriverSizes.tapTarget]) but drawn as an outline,
/// so "the thing I usually do" and "the thing I occasionally do" are told
/// apart by weight rather than by reading both labels.
class DriverSecondaryAction extends StatelessWidget {
  const DriverSecondaryAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.tone,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color? tone;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final enabled = onPressed != null && !loading;
    final accent = tone ?? colors.textPrimary;

    return SizedBox(
      height: DriverSizes.tapTarget,
      child: OutlinedButton(
        onPressed: enabled ? onPressed : null,
        style: OutlinedButton.styleFrom(
          foregroundColor: accent,
          side: BorderSide(
            color: enabled ? accent.withValues(alpha: 0.5) : colors.disabled,
            width: 1.5,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        ),
        child: loading
            ? SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: accent,
                ),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 20),
                    const SizedBox(width: AppSpacing.sm),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: enabled ? accent : colors.disabled,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
