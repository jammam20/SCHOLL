import 'package:flutter/material.dart';
import 'package:school_shared/school_shared.dart';

/// A heading for a block of the screen, with an optional count or status on
/// the trailing edge.
///
/// Thin wrapper over the shared [SectionHeader] so this app's screens all
/// space and weight their headings identically, and so a trailing widget
/// (a count, a pill) has one agreed place to live instead of being bolted
/// onto each heading differently.
class DriverSection extends StatelessWidget {
  const DriverSection({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final header = SectionHeader(title: title, subtitle: subtitle);
    if (trailing == null) return header;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: header),
        const SizedBox(width: AppSpacing.md),
        trailing!,
      ],
    );
  }
}
