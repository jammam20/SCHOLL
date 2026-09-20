import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_shared/school_shared.dart';

/// Regression: a long status label in a squeezed row used to overflow the
/// card it sat in — visible in the admin trips list as a "RIGHT OVERFLOWED
/// BY 12 PIXELS" stripe at phone width, because [StatusBadge] wrapped its
/// label in a bare `Text` inside a `mainAxisSize.min` Row and so refused to
/// shrink.
void main() {
  Widget host(double width, String label) => MaterialApp(
    locale: const Locale('ar'),
    theme: buildAppTheme(
      brand: AppBrand.admin,
      brightness: Brightness.light,
      locale: const Locale('ar'),
    ),
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: width,
          child: Row(
            children: [
              const Expanded(child: Text('خط بن مسعود - الصباح')),
              const SizedBox(width: 8),
              Flexible(
                child: StatusBadge(label: label, tone: StatusTone.info),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  testWidgets('a long label in a tight row does not overflow', (tester) async {
    await tester.pumpWidget(host(120, 'في الطريق — متأخرة'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a narrow phone-width card still does not overflow', (
    tester,
  ) async {
    // 293 logical pixels is what the admin trip card actually offered its
    // content at the width this overflowed on.
    await tester.pumpWidget(host(293, 'في الطريق'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the label is still shown in full when there is room', (
    tester,
  ) async {
    await tester.pumpWidget(host(600, 'في الطريق'));
    expect(tester.takeException(), isNull);
    expect(find.text('في الطريق'), findsOneWidget);
  });
}
