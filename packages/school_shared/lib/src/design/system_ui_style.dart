import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Keeps the status bar and gesture-navigation bar legible against
/// whatever this app is currently showing, on every screen — not just the
/// ones whose own `AppBar` happens to set a style.
///
/// Without this, the system chrome's icon colour is whatever the OS last
/// had (commonly light/white) until some widget explicitly says otherwise.
/// That gap is exactly where a plain white loading state, or the native
/// splash before Flutter's first frame, showed the clock and signal icons
/// in white-on-white — readable nowhere. Passed as `MaterialApp.builder`,
/// this wraps the whole navigator (so it also covers dialogs and bottom
/// sheets) in one `AnnotatedRegion` that is recomputed from the resolved
/// theme's own brightness, so it always matches — light theme gets dark
/// icons, dark theme gets light ones, with no per-screen upkeep.
///
/// The native splash itself (before Flutter attaches at all) is a separate,
/// per-platform concern — see each app's `android/app/.../styles.xml`
/// (`android:windowLightStatusBar`) — this only covers the Flutter-drawn
/// lifetime of the app, which is everything after that.
Widget wrapWithSystemUiStyle(BuildContext context, Widget? child) {
  final theme = Theme.of(context);
  final isDark = theme.brightness == Brightness.dark;

  return AnnotatedRegion<SystemUiOverlayStyle>(
    value: SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: theme.colorScheme.surface,
      systemNavigationBarIconBrightness: isDark
          ? Brightness.light
          : Brightness.dark,
      systemNavigationBarDividerColor: Colors.transparent,
    ),
    child: child ?? const SizedBox.shrink(),
  );
}
