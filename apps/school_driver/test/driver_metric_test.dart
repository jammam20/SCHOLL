import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_driver/design/driver_design.dart';
import 'package:school_shared/school_shared.dart';

/// Regression cover for a count that read backwards in Arabic.
///
/// "1 / 8" was built as two separate LTR islands — the number in one
/// `Directionality`, the " / 8" in another — inside a row that inherits the
/// app's RTL direction. The row then laid the two islands out right to
/// left, so the driver's live-trip card showed "/ 8 1" and the number that
/// matters most on the screen was the last thing read.
///
/// The invariant these tests hold is positional, not textual: whatever the
/// ambient direction, the value is drawn before the total.
void main() {
  Widget host(TextDirection direction) => MaterialApp(
    theme: buildAppTheme(
      brand: AppBrand.driver,
      brightness: Brightness.light,
      locale: const Locale('ar'),
    ),
    home: Directionality(
      textDirection: direction,
      child: const Scaffold(
        body: Center(
          child: DriverMetric(value: 1, total: 8, label: 'ركبوا'),
        ),
      ),
    ),
  );

  for (final direction in TextDirection.values) {
    testWidgets('count reads value-then-total in $direction', (tester) async {
      await tester.pumpWidget(host(direction));
      await tester.pumpAndSettle();

      final value = tester.getTopLeft(find.text('1')).dx;
      final total = tester.getTopLeft(find.text(' / 8')).dx;

      expect(
        value,
        lessThan(total),
        reason: 'the value must be drawn to the left of its total so the '
            'pair reads as "1 / 8" in $direction',
      );
    });
  }

  testWidgets('a metric with no total still renders its value', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(
          brand: AppBrand.driver,
          brightness: Brightness.light,
          locale: const Locale('ar'),
        ),
        home: const Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Center(child: DriverMetric(value: 3, label: 'فاضل')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('3'), findsOneWidget);
    expect(find.textContaining('/'), findsNothing);
  });
}
