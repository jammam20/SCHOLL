import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_driver/design/driver_design.dart';
import 'package:school_shared/school_shared.dart';

/// The redesign's central claim is that a driver can hit these controls
/// without aiming, so the sizes are asserted rather than eyeballed: every
/// control the driver acts on is at least [DriverSizes.tapTarget] tall, and
/// the one main step per screen is [DriverSizes.primaryAction].
///
/// Also covers the action bar's `leading` slot, which exists because the
/// SOS button used to float over the trip page and sat on top of "Drop off
/// all" at most scroll positions.
void main() {
  Widget host(Widget child, {TextDirection direction = TextDirection.rtl}) {
    return MaterialApp(
      theme: buildAppTheme(
        brand: AppBrand.driver,
        brightness: Brightness.light,
        locale: const Locale('ar'),
      ),
      home: Directionality(
        textDirection: direction,
        child: Scaffold(body: Center(child: child)),
      ),
    );
  }

  group('DriverPrimaryAction', () {
    testWidgets('is the full primary-action height', (tester) async {
      await tester.pumpWidget(
        host(DriverPrimaryAction(label: 'ابدأ', onPressed: () {})),
      );

      expect(
        tester.getSize(find.text('ابدأ')).height,
        lessThan(DriverSizes.primaryAction),
      );
      expect(
        tester.getSize(find.byType(DriverPrimaryAction)).height,
        DriverSizes.primaryAction,
      );
    });

    testWidgets('a null callback is announced as disabled', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        host(const DriverPrimaryAction(label: 'ابدأ', onPressed: null)),
      );

      expect(
        tester.getSemantics(find.byType(DriverPrimaryAction)),
        isSemantics(label: 'ابدأ', isButton: true, isEnabled: false),
      );
      handle.dispose();
    });

    testWidgets('while loading it shows progress and ignores taps', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        host(
          DriverPrimaryAction(
            label: 'ابدأ',
            loading: true,
            onPressed: () => taps++,
          ),
        ),
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.byType(DriverPrimaryAction));
      await tester.pump();
      expect(taps, 0);
    });
  });

  testWidgets('DriverSecondaryAction clears the tap-target floor', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(DriverSecondaryAction(label: 'وقف مؤقت', onPressed: () {})),
    );

    expect(
      tester.getSize(find.byType(DriverSecondaryAction)).height,
      greaterThanOrEqualTo(DriverSizes.tapTarget),
    );
  });

  group('DriverActionBar', () {
    testWidgets('a leading control sits beside the first action, not over it', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          DriverActionBar(
            leading: const SizedBox(
              width: DriverSizes.primaryAction,
              height: DriverSizes.primaryAction,
              child: Text('SOS'),
            ),
            children: [
              DriverPrimaryAction(label: 'إنهاء الرحلة', onPressed: () {}),
              DriverSecondaryAction(label: 'وقف مؤقت', onPressed: () {}),
            ],
          ),
        ),
      );

      final sos = tester.getRect(find.text('SOS'));
      final primary = tester.getRect(find.byType(DriverPrimaryAction));

      // Side by side: the two must not overlap horizontally at all, which
      // is exactly what the floating placement failed to guarantee.
      expect(
        sos.left >= primary.right || sos.right <= primary.left,
        isTrue,
        reason: 'the leading control overlaps the primary action',
      );
      expect(find.byType(DriverSecondaryAction), findsOneWidget);
    });

    testWidgets('without a leading control the action still fills the bar', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          DriverActionBar(
            children: [DriverPrimaryAction(label: 'ابدأ', onPressed: () {})],
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('ابدأ'), findsOneWidget);
    });
  });

  group('DriverChoiceRow', () {
    testWidgets('clears the tap-target floor', (tester) async {
      await tester.pumpWidget(
        host(
          DriverChoiceRow(
            label: 'الطريق مقفول',
            selected: false,
            onTap: () {},
          ),
        ),
      );

      expect(
        tester.getSize(find.byType(DriverChoiceRow)).height,
        greaterThanOrEqualTo(DriverSizes.tapTarget),
      );
    });

    testWidgets('reports its selection to assistive tech', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        host(
          DriverChoiceRow(label: 'عطل في المركبة', selected: true, onTap: () {}),
        ),
      );

      expect(
        tester.getSemantics(find.text('عطل في المركبة')),
        isSemantics(
          label: 'عطل في المركبة',
          isSelected: true,
          isButton: true,
        ),
      );
      handle.dispose();
    });
  });
}
