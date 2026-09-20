import 'package:flutter/material.dart';

import '../app_theme.dart';

/// One consistent icon/color per outcome, replacing ad-hoc
/// `ScaffoldMessenger.of(context).showSnackBar(...)` calls that previously
/// varied screen to screen. See `design-system/MASTER.md` §8/§9.
class AppSnackbar {
  AppSnackbar._();

  static void success(
    BuildContext context,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
  }) => _show(
    context,
    message,
    Icons.check_circle_rounded,
    context.appColors.success,
    actionLabel: actionLabel,
    onAction: onAction,
  );

  static void error(
    BuildContext context,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
  }) => _show(
    context,
    message,
    Icons.error_rounded,
    context.appColors.error,
    actionLabel: actionLabel,
    onAction: onAction,
  );

  static void info(
    BuildContext context,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
  }) => _show(
    context,
    message,
    Icons.info_rounded,
    context.appColors.info,
    actionLabel: actionLabel,
    onAction: onAction,
  );

  static void warning(
    BuildContext context,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
  }) => _show(
    context,
    message,
    Icons.warning_rounded,
    context.appColors.warning,
    actionLabel: actionLabel,
    onAction: onAction,
  );

  static void _show(
    BuildContext context,
    String message,
    IconData icon,
    Color color, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text(message)),
            ],
          ),
          // Only ever an explicit next step (e.g. "Open settings" for a
          // permanently-denied permission) — never a generic dismiss,
          // which the snackbar already offers by swiping/timing out.
          action: (actionLabel == null || onAction == null)
              ? null
              : SnackBarAction(label: actionLabel, onPressed: onAction),
        ),
      );
  }
}
