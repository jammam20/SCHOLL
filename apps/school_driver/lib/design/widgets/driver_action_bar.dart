import 'package:flutter/material.dart';
import 'package:school_shared/school_shared.dart';

/// Pins the screen's actions to the bottom of the viewport instead of
/// leaving them at the end of a scroll.
///
/// On the trip screen the map and the student list are both long, so the
/// action the driver came to perform used to sit below the fold: they had
/// to scroll past everything to reach "Complete". Keeping it docked means
/// the primary step is reachable at any scroll position, which is the whole
/// point of the screen.
///
/// Sits above the system gesture inset so the button is never half under
/// the navigation bar on a gesture-navigation phone.
class DriverActionBar extends StatelessWidget {
  const DriverActionBar({super.key, required this.children, this.leading});

  final List<Widget> children;

  /// A square control pinned beside the first action — the SOS button.
  ///
  /// It lives here rather than floating over the page because a floating
  /// button is fixed to the viewport while the content scrolls underneath
  /// it: on the trip screen it sat squarely on top of "Drop off all" at
  /// most scroll positions, hiding a control that records eight children
  /// as handed over. Docked, it is always reachable and never covers
  /// anything.
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final leading = this.leading;

    return Container(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.md + MediaQuery.viewPaddingOf(context).bottom,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.border)),
        boxShadow: AppShadows.level1(colors.textPrimary),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpacing.sm),
            if (i == 0 && leading != null)
              Row(
                children: [
                  leading,
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(child: children[i]),
                ],
              )
            else
              children[i],
          ],
        ],
      ),
    );
  }
}
