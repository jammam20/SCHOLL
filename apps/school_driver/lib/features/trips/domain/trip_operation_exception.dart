import 'package:school_shared/school_shared.dart';

import 'trip_completion_guard.dart' show schoolArrivalRadiusMetres;

/// Why a trip/boarding operation was refused — a stable, checkable
/// identity for callers (the bloc, tests) rather than string-matching a
/// message. [message] is a plain, driver-facing sentence (this app has no
/// l10n layer for trip action errors yet — see the existing
/// `state.actionError` convention in TripsBloc — so this matches that,
/// deliberately not raw Firestore/Dart exception text).
enum TripOperationError {
  invalidTransition,
  unauthorized,
  tripNotFound,
  studentNotOnTrip,
  studentAbsent,
  studentNotBoarded,
  tripNotActive,
  invalidStopOrder,
  emergencyAlreadyActive,
  emergencyNotFound,
  emergencyAlreadyResolved,
  locationUnavailable,
  // Production hardening: bus capacity server enforcement — the boarding
  // transaction re-reads the assigned bus's capacity and the trip's live
  // onboard count from the server on every attempt (see
  // StopOrderRepository.markBoarded), so this can never be bypassed by a
  // stale client count, and Firestore's own transaction retry-on-conflict
  // behavior makes two simultaneous boarding requests resolve one-at-a-time
  // rather than racing past each other.
  busCapacityExceeded,
  // Business rule: a student may only be recorded as dropped off once the
  // bus is actually close to the school — see [checkDropOffEligibility] and
  // [schoolArrivalRadiusMetres]. Also covers "can't tell" (the school has no
  // location set, or the bus has no live fix yet): either way closeness
  // can't be verified, so the action is refused rather than waved through.
  notNearSchool,
  // Business rule: the mirror of [notNearSchool] for the half of a trip
  // that happens at the child's own door — an outbound pickup or a return
  // drop-off. Also covers "can't tell" for the same reason.
  notNearPickupPoint,
}

class TripOperationException implements Exception {
  const TripOperationException(this.error, this.message);

  final TripOperationError error;
  final String message;

  @override
  String toString() => message;
}

/// Reuses TripStatus.canTransitionTo (school_shared) — the same state
/// machine firestore.rules' isValidTripTransition mirrors server-side —
/// instead of re-deciding valid transitions here. Throws with a message
/// naming the actual current/attempted statuses so "why was this
/// rejected" is never a mystery.
void assertCanTransition(TripStatus current, TripStatus next) {
  if (!current.canTransitionTo(next)) {
    throw TripOperationException(
      TripOperationError.invalidTransition,
      "Can't move this trip from ${current.name} to ${next.name}.",
    );
  }
}

/// Every write in this app is already scoped to `driverId == currentUser`
/// by both the trips query (TripsRepository.watchMyTrips) and
/// firestore.rules — this is a third, cheap check at the point of write,
/// for defense in depth against a stale/tampered client reference rather
/// than a gap either of those leaves open in normal use.
void assertOwnership({
  required String tripDriverId,
  required String currentUserId,
}) {
  if (tripDriverId != currentUserId) {
    throw const TripOperationException(
      TripOperationError.unauthorized,
      'You are not the driver assigned to this trip.',
    );
  }
}

/// Whether marking [studentId] boarded should actually happen right now.
/// [BoardingEligibility.alreadyBoarded] is not an error — the caller
/// treats it as a no-op success, which is what makes a repeated tap/retry
/// idempotent instead of failing on the second attempt.
/// Where the bus has to actually be for a boarding or a drop-off to be a
/// truthful record of what happened.
///
/// Which one applies is a function of the trip's direction, not of the
/// action: an outbound trip collects each child at their own door and hands
/// them all over at the school gate, and a return trip does exactly the
/// mirror image. So the gate is
///
/// * outbound: board at [ProximityTarget.pickupPoint], drop off at
///   [ProximityTarget.school]
/// * return:   board at [ProximityTarget.school], drop off at
///   [ProximityTarget.pickupPoint]
///
/// The school's radius is the fixed [schoolArrivalRadiusMetres]; a pickup
/// point's is the parent's own [Student.pickupRadiusMetres], because it is
/// their doorstep and only they know how far from it still counts as "at
/// our place".
enum ProximityTarget { school, pickupPoint }

enum BoardingEligibility {
  eligible,
  alreadyBoarded,
  absent,
  tripNotActive,
  studentNotOnTrip,
  // Production hardening: bus capacity server enforcement.
  busAtCapacity,
  // Business rule: a student may only be recorded as boarded while the bus
  // is actually where that boarding is supposed to happen — see
  // [checkBoardingEligibility]'s [enforceProximityTo].
  notNearPickupPoint,
  notNearSchool,
}

/// [busCapacity] and [droppedOffStudents] back the bus-capacity check
/// (Production hardening: previously this was a client-only warning in the
/// admin app's "Add trip" dialog — see admin_home_page.dart's
/// `_isOverCapacity` — with nothing stopping a direct write from exceeding
/// it). [busCapacity] of `null` means the bus has no configured capacity,
/// which is treated as unlimited (matching `SchoolBus.capacity`'s own
/// optional-field semantics) rather than silently blocking every boarding
/// on a bus nobody ever set a seat count for.
///
/// The onboard count is `boardedStudents.length - droppedOffStudents.length`
/// rather than a separately-tracked counter: `droppedOffStudents` is always
/// a subset of `boardedStudents` (see [checkDropOffEligibility] — a student
/// can't be dropped off without having boarded first), so this is exactly
/// "how many students are physically on the bus right now", recomputed
/// fresh from the trip document on every single boarding attempt.
/// Business rule (a boarding is only real where it actually happened):
/// [enforceProximityTo] is the caller's decision, not something this
/// function infers — StopOrderRepository.markBoarded derives it from the
/// trip's direction (see [ProximityTarget]).
///
/// [radiusMetres] is the radius of whichever target is being enforced: the
/// parent's own [Student.pickupRadiusMetres] for a pickup point, or
/// [schoolArrivalRadiusMetres] for the school.
///
/// A target with no coordinates is treated differently per target, because
/// the two cases mean opposite things. A school with no location is a
/// misconfigured school and is refused — the same stance
/// [checkTripCompletion] takes. A student with no pickup point has no door
/// to be near at all, so the rule simply cannot apply to them and the
/// action goes through; refusing would make that student impossible to
/// handle rather than safer. Once a pickup point *does* exist, an
/// unverifiable position (no live GPS fix) is refused exactly like being
/// too far away.
BoardingEligibility checkBoardingEligibility({
  required TripStatus tripStatus,
  required List<String> stopOrder,
  required Set<String> boardedStudents,
  required Set<String> droppedOffStudents,
  required String studentId,
  required bool studentIsAbsentToday,
  int? busCapacity,
  ProximityTarget? enforceProximityTo,
  bool targetHasLocation = true,
  double? metresFromTarget,
  double radiusMetres = defaultPickupRadiusMetres,
}) {
  if (tripStatus != TripStatus.active) {
    return BoardingEligibility.tripNotActive;
  }
  if (!stopOrder.contains(studentId)) {
    return BoardingEligibility.studentNotOnTrip;
  }
  if (boardedStudents.contains(studentId)) {
    return BoardingEligibility.alreadyBoarded;
  }
  if (studentIsAbsentToday) return BoardingEligibility.absent;
  if (busCapacity != null) {
    final onboardNow = boardedStudents.length - droppedOffStudents.length;
    if (onboardNow >= busCapacity) return BoardingEligibility.busAtCapacity;
  }
  if (enforceProximityTo != null) {
    final unverifiable = !targetHasLocation || metresFromTarget == null;
    final tooFar = metresFromTarget != null && metresFromTarget > radiusMetres;
    final blocked = switch (enforceProximityTo) {
      ProximityTarget.school => unverifiable || tooFar,
      ProximityTarget.pickupPoint =>
        targetHasLocation && (unverifiable || tooFar),
    };
    if (blocked) {
      return switch (enforceProximityTo) {
        ProximityTarget.pickupPoint => BoardingEligibility.notNearPickupPoint,
        ProximityTarget.school => BoardingEligibility.notNearSchool,
      };
    }
  }
  return BoardingEligibility.eligible;
}

enum DropOffEligibility {
  eligible,
  alreadyDroppedOff,
  notBoarded,
  tripNotActive,
  studentNotOnTrip,
  // Business rule: dropping a student off must happen where that hand-over
  // actually is — see [checkDropOffEligibility]'s [enforceProximityTo].
  notNearSchool,
  notNearPickupPoint,
}

/// Whether marking [studentId] dropped off should actually happen right
/// now. Deliberately shaped exactly like [checkBoardingEligibility] — same
/// pure-function-returning-an-enum contract, same "the already-done case is
/// not an error" rule — so the two halves of ridership (picked up, handed
/// over) can never drift into two different notions of what's allowed.
///
/// [DropOffEligibility.alreadyDroppedOff] is checked *before*
/// [DropOffEligibility.notBoarded] so that a repeated tap stays idempotent
/// even in the odd case where a student's boarding record was removed
/// out from under an already-recorded drop-off — the drop-off already
/// happened, and re-reporting it as "not boarded" would be a lie about a
/// fact this trip already recorded.
///
/// Business rule (a hand-over is only real where it actually happened):
/// [enforceProximityTo] is the caller's own decision, not something this
/// function infers from [stopOrder] — StopOrderRepository.markDroppedOff
/// derives it from the trip's direction, which is what decides where a
/// drop-off physically happens: an outbound trip hands every student over
/// together at the school gate, a return trip hands each one over at their
/// own door (see [ProximityTarget]).
///
/// [radiusMetres] is whichever target's radius applies —
/// [schoolArrivalRadiusMetres] for the school, or the parent's own
/// [Student.pickupRadiusMetres] for that child's pickup point. Null
/// ([enforceProximityTo] omitted) keeps every pre-existing caller — this
/// app's own test suite included — exercising exactly the behavior they
/// always had.
///
/// A target with no coordinates is treated differently per target, because
/// the two cases mean opposite things. A school with no location is a
/// misconfigured school and is refused — the same stance
/// [checkTripCompletion] takes. A student with no pickup point has no door
/// to be near at all, so the rule simply cannot apply to them and the
/// action goes through; refusing would make that student impossible to
/// handle rather than safer. Once a pickup point *does* exist, an
/// unverifiable position (no live GPS fix) is refused exactly like being
/// too far away.
DropOffEligibility checkDropOffEligibility({
  required TripStatus tripStatus,
  required List<String> stopOrder,
  required Set<String> boardedStudents,
  required Set<String> droppedOffStudents,
  required String studentId,
  ProximityTarget? enforceProximityTo,
  bool targetHasLocation = true,
  double? metresFromTarget,
  double radiusMetres = schoolArrivalRadiusMetres,
}) {
  if (tripStatus != TripStatus.active) {
    return DropOffEligibility.tripNotActive;
  }
  if (!stopOrder.contains(studentId)) {
    return DropOffEligibility.studentNotOnTrip;
  }
  if (droppedOffStudents.contains(studentId)) {
    return DropOffEligibility.alreadyDroppedOff;
  }
  if (!boardedStudents.contains(studentId)) {
    return DropOffEligibility.notBoarded;
  }
  if (enforceProximityTo != null) {
    final unverifiable = !targetHasLocation || metresFromTarget == null;
    final tooFar = metresFromTarget != null && metresFromTarget > radiusMetres;
    final blocked = switch (enforceProximityTo) {
      ProximityTarget.school => unverifiable || tooFar,
      ProximityTarget.pickupPoint =>
        targetHasLocation && (unverifiable || tooFar),
    };
    if (blocked) {
      return switch (enforceProximityTo) {
        ProximityTarget.school => DropOffEligibility.notNearSchool,
        ProximityTarget.pickupPoint => DropOffEligibility.notNearPickupPoint,
      };
    }
  }
  return DropOffEligibility.eligible;
}

/// A trip's stop order may only be *reordered* — every reorder must carry
/// exactly the same set of stop ids as the one it replaces (no stop
/// silently dropped, none duplicated, none invented). Applying this before
/// every write is what keeps "the driver reordered stops by hand" from
/// ever being able to desync from "who's actually on this trip".
bool isValidStopReorder({
  required List<String> currentOrder,
  required List<String> newOrder,
}) {
  if (newOrder.toSet().length != newOrder.length) return false;
  final currentSet = currentOrder.toSet();
  final newSet = newOrder.toSet();
  return currentSet.length == newSet.length && currentSet.containsAll(newSet);
}

/// The trip (if any) that should currently have live GPS tracking running,
/// given a driver's full trip list — exactly a trip in [TripStatus.active]
/// or [TripStatus.emergency]. Used by TripsBloc to make the GPS stream
/// match what the trip list actually says is happening any time a new
/// snapshot arrives (including the very first one after an app launch or
/// process restart), rather than only reacting to the button tap that
/// originally started it — so a trip that was already active when the app
/// (re)opened is never silently left untracked. A driver is expected to
/// have at most one active/emergency trip at a time per the trip-status
/// transition rules; if more than one is somehow found, the first one
/// found wins rather than tracking none.
SchoolTrip? tripNeedingTracking(List<SchoolTrip> trips) {
  for (final trip in trips) {
    if (trip.status == TripStatus.active ||
        trip.status == TripStatus.emergency) {
      return trip;
    }
  }
  return null;
}
