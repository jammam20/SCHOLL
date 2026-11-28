// Patrol E2E — return trip, part 2: resume after the admin resolves the
// emergency (phase 7, notes 1, 10, 11, 12).
//
// Runs against the LOCAL emulators. Run order:
//   1. patrol_seed.cjs --reset
//   2. return_trip_emergency_test.dart (raises the emergency)
//   3. patrol_resolve_emergency.cjs (the admin step, between runs)
//   4. THIS test — the trip must be active again, the four buttons back,
//      the "Emergency resolved" banner shown, and the run must finish
//      with Drop off all + Complete.
//
// Run (emulators up, emergency already resolved):
//   patrol test --target patrol_test/return_trip_resume_test.dart \
//     -d chrome --dart-define=USE_FIREBASE_EMULATOR=true \
//     --web-executable-path=/opt/meta-chromium/chrome \
//     --web-permissions='["geolocation"]' \
//     --web-geolocation='{"latitude":30.01946,"longitude":31.30374}' \
//     --web-headless
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import 'patrol_helpers.dart';

void main() {
  patrolTest('return trip: resume after resolve, drop all, complete', (
    $,
  ) async {
    await launchDriverApp($);
    await signInAsDriver($);

    await $.waitUntilVisible($('Return home'));
    await $('Return home').tap();

    // The trip is active again (note 1: the deadlock is gone) and the
    // driver is told the emergency was resolved (note 12).
    await $.waitUntilVisible($('En route'));
    await $.waitUntilVisible($('Emergency resolved'));
    expect(
      $('Your school resolved the emergency — the trip has resumed.').exists,
      isTrue,
    );
    // All four action buttons are back (note 11).
    expect($('Pause').exists, isTrue);
    expect($('Complete trip').exists, isTrue);

    // The three children are still aboard from part 1 — drop them all
    // with the bulk button (note 10).
    await $.waitUntilVisible($('3 / 3 picked up'));
    await $('Drop off all (3)').tap();
    await $.waitUntilVisible($('Drop off all'));
    await $('Drop off all').tap();
    await $.waitUntilVisible($('3 / 3 picked up · 3 dropped off'));

    await $('Complete trip').tap();
    await $.waitUntilVisible($('Not now'));
    await $('Not now').tap();
    await $.waitUntilVisible($('Completed'));
  });
}
