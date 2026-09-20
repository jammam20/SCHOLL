import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_driver/design/driver_design.dart';
import 'package:school_shared/school_shared.dart';

/// Regression cover for a card that rendered as a correctly sized, entirely
/// empty rectangle on a real device.
///
/// The cause was invisible to `flutter analyze` and to every test that only
/// built the tree: an accented [DriverSurface] carried a *non-uniform*
/// border together with a `borderRadius`, which `BoxDecoration` refuses to
/// paint. The throw happened inside `RenderDecoratedBox.paint`, so the
/// decoration aborted and the card's children were never painted at all —
/// the driver's live-trip card showed nothing but its own background.
///
/// These tests paint the surface (rather than only pumping it) and assert
/// the children survive, in both text directions and both nesting shapes
/// that previously broke it.
void main() {
  Widget host({
    required Widget child,
    TextDirection direction = TextDirection.rtl,
  }) {
    return MaterialApp(
      theme: buildAppTheme(
        brand: AppBrand.driver,
        brightness: Brightness.light,
        locale: const Locale('ar'),
      ),
      home: Directionality(
        textDirection: direction,
        child: Scaffold(body: child),
      ),
    );
  }

  for (final direction in TextDirection.values) {
    testWidgets('accented surface paints its child in $direction', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          direction: direction,
          child: const DriverSurface(
            accent: Color(0xFF1E5FA8),
            elevated: true,
            child: Text('live trip'),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('live trip'), findsOneWidget);
    });
  }

  testWidgets('accented surface survives an unbounded-height list', (
    tester,
  ) async {
    // The earlier attempt at a leading accent strip used a `Row` with
    // `CrossAxisAlignment.stretch`, which asks for an infinite height here.
    await tester.pumpWidget(
      host(
        child: ListView(
          children: const [
            DriverSurface(
              accent: Color(0xFFD32F2F),
              child: Text('first'),
            ),
            DriverSurface(child: Text('second')),
          ],
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('first'), findsOneWidget);
    expect(find.text('second'), findsOneWidget);
  });

  testWidgets('plain surface still paints its child', (tester) async {
    await tester.pumpWidget(
      host(child: const DriverSurface(child: Text('finished trip'))),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('finished trip'), findsOneWidget);
  });
}
