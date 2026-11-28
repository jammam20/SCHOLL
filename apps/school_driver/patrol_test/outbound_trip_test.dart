// Patrol E2E — outbound trip, full journey (phase 7, notes 2, 3, 4, 5,
// 7, 9, 10, 13, 14, 34, 36).
//
// Runs against the LOCAL emulators (seed: firebase/tests/patrol_seed.cjs).
// Geolocation is pre-granted by the Patrol CLI flags
// (--web-permissions='["geolocation"]' --web-geolocation='{...school...}'),
// so no browser permission prompt appears: the point of the grant is that
// the Start tap proceeds straight to the inspection and the trip goes
// active from the first tap. The prompt itself can only be watched in a
// headed browser with permissions unset — see MANUAL_CHECKLIST.md.
//
// Run (emulators up + seeded):
//   patrol test --target patrol_test/outbound_trip_test.dart -d chrome \
//     --dart-define=USE_FIREBASE_EMULATOR=true \
//     --web-executable-path=/opt/meta-chromium/chrome \
//     --web-permissions='["geolocation"]' \
//     --web-geolocation='{"latitude":30.01946,"longitude":31.30374}' \
//     --web-headless
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import 'patrol_helpers.dart';

void main() {
  patrolTest('outbound trip: start, board 3, pause/resume, drop 3, complete', (
    $,
  ) async {
    await launchDriverApp($);
    await signInAsDriver($);

    // Home list: the outbound card is the one labelled "To school".
    await $.waitUntilVisible($('To school'));
    await $('To school').tap();

    // Start trip (permission is pre-granted, so the tap must proceed
    // straight to the pre-trip inspection — note 2).
    await $.waitUntilVisible($('Start trip'));
    await $('Start trip').tap();
    await answerPreTripInspection($);

    // The trip goes active from the first tap (note 3: no dead taps).
    await $.waitUntilVisible($('En route'));

    // Board all three. The counter is the assertion: each tap moves it.
    await $.waitUntilVisible($('0 / 3 picked up'));
    await $('Board').at(0).tap();
    await $.waitUntilVisible($('1 / 3 picked up'));
    await $('Board').at(0).tap();
    await $.waitUntilVisible($('2 / 3 picked up'));
    await $('Board').at(0).tap();
    await $.waitUntilVisible($('3 / 3 picked up'));

    // Note 10: the bulk button is visible once everyone is aboard.
    expect($('Drop off all (3)').exists, isTrue);

    // Pause and resume answer on the first tap (note 3).
    await $('Pause').tap();
    await $.waitUntilVisible($('Resume'));
    await $('Resume').tap();
    await $.waitUntilVisible($('En route'));

    // Drop off one by one; the counter tracks each drop.
    await $('Drop off').at(0).tap();
    await $.waitUntilVisible($('3 / 3 picked up · 1 dropped off'));
    await $('Drop off').at(0).tap();
    await $.waitUntilVisible($('3 / 3 picked up · 2 dropped off'));
    await $('Drop off').at(0).tap();
    await $.waitUntilVisible($('3 / 3 picked up · 3 dropped off'));

    // Complete (the bus is at the school pin, inside the 300 m guard).
    // Decline the post-trip check for this run — the check itself is
    // covered by the widget tests; the completion is what matters here.
    await $('Complete trip').tap();
    await $.waitUntilVisible($('Not now'));
    await $('Not now').tap();
    await $.waitUntilVisible($('Completed'));
  });
}
