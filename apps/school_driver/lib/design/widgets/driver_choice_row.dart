import 'package:flutter/material.dart';
import 'package:school_shared/school_shared.dart';

import '../driver_tokens.dart';

/// One option in a short list the driver picks from — an incident type, an
/// emergency type.
///
/// This exists to replace `DropdownButtonFormField`, which is the wrong
/// control here twice over: it hides every option but one behind a tap, and
/// it opens a menu whose entries are laid out at text height. Both dialogs
/// that used one are opened in the middle of something going wrong, where
/// the driver needs to see the whole list at once and hit an entry without
/// aiming. Rendering every option costs a little height and buys a choice
/// that can be made in one look and one tap.
///
/// Selection is carried by a filled radio glyph, a heavier label *and* a
/// tinted outline, so it never depends on colour alone.
class DriverChoiceRow extends StatelessWidget {
  const DriverChoiceRow({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.tone,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// The colour that marks the selection — the emergency red on an
  /// emergency, the informational blue on an ordinary incident.
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final accent = tone ?? colors.info;

    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? accent.withValues(alpha: 0.10) : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Container(
            constraints: const BoxConstraints(minHeight: DriverSizes.tapTarget),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: selected ? accent : colors.border,
                width: selected ? 2 : 1,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: selected ? accent : colors.textMuted,
                  size: 22,
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                      color: selected ? accent : colors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
