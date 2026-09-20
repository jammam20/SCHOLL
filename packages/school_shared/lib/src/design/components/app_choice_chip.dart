import 'package:flutter/material.dart';

import '../app_theme.dart';

/// A [ChoiceChip] with explicit, theme-token-driven colors for both its
/// selected and unselected states.
///
/// The stock Material 3 `ChoiceChip` (as configured by the shared
/// `chipTheme` in `AppTheme` — see `app_theme.dart`, which sets
/// `side: BorderSide.none` app-wide) leans on colors computed from the
/// generated `colorScheme`. In this app's *light* theme that puts an
/// unselected chip's fill close enough to white — with no border left to
/// separate it — that it became visually indistinguishable from the
/// surface it sits on (found on the Community page's category/filter
/// chips, where a light-mode "section" effectively disappeared). This
/// widget gives every chip a real fill and a `border`-token edge in both
/// selection states, verified in both themes, without touching the shared
/// `chipTheme` every other chip in the four apps still relies on.
class AppChoiceChip extends StatelessWidget {
  const AppChoiceChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final Widget label;
  final bool selected;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final theme = Theme.of(context);
    final seed = theme.colorScheme.primary;
    final isDark = theme.brightness == Brightness.dark;

    return ChoiceChip(
      label: label,
      selected: selected,
      onSelected: onSelected,
      showCheckmark: false,
      backgroundColor: colors.surfaceElevated,
      selectedColor: seed.withValues(alpha: isDark ? 0.30 : 0.16),
      side: BorderSide(
        color: selected ? seed.withValues(alpha: 0.55) : colors.border,
      ),
      labelStyle: TextStyle(
        color: selected ? seed : colors.textSecondary,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}
