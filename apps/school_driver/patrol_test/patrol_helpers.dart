// Shared helpers for the driver Patrol tests (phase 7).
//
// The app is launched against the LOCAL Firebase emulators
// (`--dart-define=USE_FIREBASE_EMULATOR=true`, see
// DriverApp._connectToEmulatorsIfRequested) with data from
// `firebase/tests/patrol_seed.cjs` — never production.
//
// Credentials come from the seed and are test-only accounts that exist
// solely on the local Auth emulator.
import 'package:flutter/material.dart';
import 'package:patrol/patrol.dart';
import 'package:school_driver/app/app.dart';
import 'package:school_driver/app/app_settings.dart';
import 'package:school_driver/design/widgets/driver_surface.dart';

const patrolDriverEmail = 'driver@patrol.test';
const patrolDriverPassword = 'PatrolTest@1';

/// Boots the real driver app (same startup as main.dart, minus push
/// wiring, which needs no emulator) and walks past onboarding to the
/// login screen.
Future<void> launchDriverApp(PatrolIntegrationTester $) async {
  await AppSettings.load();
  await DriverApp.initializeFirebase();
  await $.pumpWidgetAndSettle(const DriverApp());

  // Onboarding shows on a fresh profile: tap Next through the slides,
  // then Get started. On a profile that already saw it, the login screen
  // is already showing and neither button exists.
  for (var i = 0; i < 6; i++) {
    if ($('Get started').exists) {
      await $('Get started').tap();
      break;
    }
    if ($('Next').exists) {
      await $('Next').tap();
      await $.pumpAndSettle();
    } else {
      break;
    }
  }
  await $.waitUntilVisible($('Sign in'));
}

Future<void> signInAsDriver(PatrolIntegrationTester $) async {
  await $(TextField).at(0).enterText(patrolDriverEmail);
  await $(TextField).at(1).enterText(patrolDriverPassword);
  await $('Sign in').tap();
}

/// Answers the six pre-trip inspection items OK and submits.
/// Each item is scoped by its own label (tapping `$('OK').at(0)` six
/// times would hit the first item's button six times).
Future<void> answerPreTripInspection(PatrolIntegrationTester $) async {
  await $.waitUntilVisible($('Submit inspection'));
  const items = [
    'Brakes',
    'Tires',
    'Lights',
    'Mirrors',
    'Doors',
    'Emergency equipment',
  ];
  for (final item in items) {
    await $(DriverSurface).containing($(item)).$('OK').tap();
    await $.pumpAndSettle();
  }
  await $('Submit inspection').tap();
}
