import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_driver/design/driver_design.dart';
import 'package:school_shared/school_shared.dart';

/// The filled controls in this app all used to hardcode `Colors.white` on
/// whatever tone they were given. That is correct in light mode, where the
/// shared status colours are dark, and wrong in dark mode, where the same
/// tokens are deliberately light so they carry on a near-black page: the
/// driver's "Open trip" button rendered white text on a pale blue, and
/// "Board" white on a pale green.
///
/// These tests hold the WCAG AA floor (4.5:1) for every tone the app fills
/// a control with, in both themes, so a future tone can't be added without
/// the pairing being checked.
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  group('driverForegroundOn holds WCAG AA on every filled tone', () {
    for (final entry in {
      'light': AppColorTokens.light,
      'dark': AppColorTokens.dark,
    }.entries) {
      final theme = entry.key;
      final colors = entry.value;

      for (final tone in {
        'success': colors.success,
        'warning': colors.warning,
        'error': colors.error,
        'info': colors.info,
        'emergency': colors.emergency,
      }.entries) {
        test('$theme ${tone.key}', () {
          final foreground = driverForegroundOn(tone.value);
          expect(
            _contrast(foreground, tone.value),
            greaterThanOrEqualTo(4.5),
            reason:
                'text on the $theme-mode ${tone.key} fill is below the AA '
                'floor',
          );
        });
      }
    }

    test('it picks white on a dark fill and near-black on a light one', () {
      expect(driverForegroundOn(const Color(0xFF12161C)), Colors.white);
      expect(driverForegroundOn(const Color(0xFFF7F8FB)), isNot(Colors.white));
      // The exact pairing that was broken: dark-mode success green.
      expect(driverForegroundOn(AppColorTokens.dark.success), isNot(Colors.white));
      // …and the one that was already right: light-mode success green.
      expect(driverForegroundOn(AppColorTokens.light.success), Colors.white);
    });
  });

  testWidgets('a primary action stays legible in dark mode', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(
          brand: AppBrand.driver,
          brightness: Brightness.dark,
          locale: const Locale('ar'),
        ),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Center(
              child: DriverPrimaryAction(label: 'افتح الرحلة', onPressed: () {}),
            ),
          ),
        ),
      ),
    );

    final label = tester.widget<Text>(find.text('افتح الرحلة'));
    final background = tester
        .widget<Material>(
          find.descendant(
            of: find.byType(DriverPrimaryAction),
            matching: find.byType(Material),
          ),
        )
        .color!;

    expect(
      _contrast(label.style!.color!, background),
      greaterThanOrEqualTo(4.5),
    );
  });
}
