// integration_test fallback for the driver outbound trip (phase 7).
//
// Same journey as patrol_test/outbound_trip_test.dart, written against
// `package:integration_test` for runners that cannot use Patrol.
//
// Geolocation precondition: `flutter test -d chrome` launches Chrome
// with a fresh profile that has NOT granted location, and there is no
// CLI flag to pre-grant it — so this test stops at the permission banner
// unless the runner pre-allows location for the app origin (headed
// Chrome, allow once in chrome://settings, then re-run), or the run goes
// through Patrol (preferred — it grants geolocation per context).
// Everything after "Start trip" assumes that precondition is met.
//
// Run (emulators up + seeded with firebase/tests/patrol_seed.cjs):
//   CHROME_EXECUTABLE=/opt/meta-chromium/chrome flutter test -d chrome \
//     --dart-define=USE_FIREBASE_EMULATOR=true \
//     integration_test/outbound_trip_test.dart
//
// NOT run in phase 7 (no headed browser run was possible here) — see
// MANUAL_CHECKLIST.md for the browser steps this file mirrors.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:school_driver/app/app.dart';
import 'package:school_driver/app/app_settings.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('outbound trip: start, board 3, drop 3, complete', (
    tester,
  ) async {
    await AppSettings.load();
    await DriverApp.initializeFirebase();
    await tester.pumpWidget(const DriverApp());
    await tester.pumpAndSettle();

    // Onboarding (fresh profile): Next through the slides, Get started.
    for (var i = 0; i < 6; i++) {
      if (find.text('Get started').evaluate().isNotEmpty) {
        await tester.tap(find.text('Get started'));
        await tester.pumpAndSettle();
        break;
      }
      if (find.text('Next').evaluate().isNotEmpty) {
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
      } else {
        break;
      }
    }

    // Sign in as the seeded driver.
    await tester.enterText(find.byType(TextField).at(0), 'driver@patrol.test');
    await tester.enterText(find.byType(TextField).at(1), 'PatrolTest@1');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    // Open the outbound trip and start it.
    await tester.tap(find.text('To school'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start trip'));
    await tester.pumpAndSettle();

    // Pre-trip inspection: answer all six items OK, then submit.
    for (final item in [
      'Brakes',
      'Tires',
      'Lights',
      'Mirrors',
      'Doors',
      'Emergency equipment',
    ]) {
      final surface = find.ancestor(
        of: find.text(item),
        matching: find.byType(Column),
      );
      await tester.tap(
        find.descendant(of: surface.first, matching: find.text('OK')),
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Submit inspection'));
    await tester.pumpAndSettle();

    expect(find.text('En route'), findsOneWidget);

    // Board all three; the counter is the assertion.
    for (var n = 1; n <= 3; n++) {
      await tester.tap(find.text('Board').first);
      await tester.pumpAndSettle();
      expect(find.text('$n / 3 picked up'), findsOneWidget);
    }
    expect(find.text('Drop off all (3)'), findsOneWidget);

    // Drop off one by one.
    for (var n = 1; n <= 3; n++) {
      await tester.tap(find.text('Drop off').first);
      await tester.pumpAndSettle();
      expect(find.text('3 / 3 picked up · $n dropped off'), findsOneWidget);
    }

    await tester.tap(find.text('Complete trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.text('Completed'), findsOneWidget);
  });
}
