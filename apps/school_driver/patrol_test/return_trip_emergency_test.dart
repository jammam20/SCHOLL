// Patrol E2E — return trip, part 1: raise an emergency (phase 7,
// notes 1, 5, 6, 7, 11, 12).
//
// Runs against the LOCAL emulators (seed: firebase/tests/patrol_seed.cjs).
// After this test the return trip sits in `emergency` with three children
// aboard; the admin step is `firebase/tests/patrol_resolve_emergency.cjs`,
// then `return_trip_resume_test.dart` proves the trip resumed.
//
// Run (emulators up + seeded):
//   patrol test --target patrol_test/return_trip_emergency_test.dart \
//     -d chrome --dart-define=USE_FIREBASE_EMULATOR=true \
//     --web-executable-path=/opt/meta-chromium/chrome \
//     --web-permissions='["geolocation"]' \
//     --web-geolocation='{"latitude":30.01946,"longitude":31.30374}' \
//     --web-headless
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import 'patrol_helpers.dart';

void main() {
  patrolTest('return trip: start, board 3, raise emergency', ($) async {
    await launchDriverApp($);
    await signInAsDriver($);

    // Home list: the return card is the one labelled "Return home".
    await $.waitUntilVisible($('Return home'));
    await $('Return home').tap();

    await $.waitUntilVisible($('Start trip'));
    await $('Start trip').tap();
    await answerPreTripInspection($);
    await $.waitUntilVisible($('En route'));

    await $.waitUntilVisible($('0 / 3 picked up'));
    await $('Board').at(0).tap();
    await $.waitUntilVisible($('1 / 3 picked up'));
    await $('Board').at(0).tap();
    await $.waitUntilVisible($('2 / 3 picked up'));
    await $('Board').at(0).tap();
    await $.waitUntilVisible($('3 / 3 picked up'));

    // Raise the emergency (note 12: the driver gets a confirmation).
    await $('Emergency').tap();
    await $.waitUntilVisible($('Vehicle breakdown'));
    await $('Vehicle breakdown').tap();
    await $('Report').tap();
    await $.waitUntilVisible(
      $('Emergency reported. Your school has been alerted.'),
    );

    // The trip is now in emergency: Pause disappears, only
    // Complete/Cancel remain (note 11 — the stale-counter side is
    // covered by the rules tests; here we prove the driver's view).
    await $.waitUntilVisible($('Emergency'));
    expect($('Pause').exists, isFalse);
    expect($('Complete trip').exists, isTrue);
  });
}
