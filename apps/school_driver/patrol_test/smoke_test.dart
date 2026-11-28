// Smoke test for the Patrol setup itself (phase 7): the driver app
// boots against the local emulators and reaches the login screen.
// If this fails, the problem is the harness, not the trip flow.
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import 'patrol_helpers.dart';

void main() {
  patrolTest('smoke: driver app reaches the login screen', ($) async {
    await launchDriverApp($);
    expect($('Sign in').exists, isTrue);
  });
}
