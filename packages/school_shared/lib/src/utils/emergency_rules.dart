import '../enums/emergency_status.dart';
import '../enums/trip_status.dart';

/// Whether a driver may raise a new emergency right now. Doesn't cover "an
/// emergency is already active for this trip" — that's a stronger, more
/// specific case the trip's own status already rules out (a trip can only
/// reach `TripStatus.emergency` once, and `eligible` here requires it to
/// still be `active`/`paused`), and callers with access to live trip data
/// can surface that friendlier, more specific message before ever reaching
/// this pure check (see EmergenciesRepository.createEmergency in the
/// driver app).
enum EmergencyCreationEligibility {
  eligible,
  tripNotActive,
  locationUnavailable,
}

EmergencyCreationEligibility checkEmergencyCreationEligibility({
  required TripStatus tripStatus,
  required bool hasLocation,
}) {
  if (!hasLocation) return EmergencyCreationEligibility.locationUnavailable;
  if (tripStatus != TripStatus.active && tripStatus != TripStatus.paused) {
    return EmergencyCreationEligibility.tripNotActive;
  }
  return EmergencyCreationEligibility.eligible;
}

enum EmergencyResolutionEligibility { eligible, alreadyResolved, unauthorized }

/// Used by the admin app when resolving an emergency in its school —
/// resolving is an admin-only act (the school decides the situation is
/// over, and the trip resumes in the same transaction): `isAuthorized`
/// is true for a school admin, and the driver app has no resolve path at
/// all. "Already resolved" always means the same thing either way.
EmergencyResolutionEligibility checkEmergencyResolutionEligibility({
  required EmergencyStatus status,
  required bool isAuthorized,
}) {
  if (status == EmergencyStatus.resolved) {
    return EmergencyResolutionEligibility.alreadyResolved;
  }
  if (!isAuthorized) return EmergencyResolutionEligibility.unauthorized;
  return EmergencyResolutionEligibility.eligible;
}

/// The trip status an admin-resolved emergency resumes to: the status
/// recorded on the emergency itself when it was raised (`active` or
/// `paused`). A missing or unrecognised value — an emergency raised
/// before `statusBeforeEmergency` was recorded — resumes to `active`:
/// the trip was overwhelmingly likely running, and a paused trip resumed
/// as active only asks its driver to pause again, while the reverse
/// (resuming a running trip as paused) would silently stop a bus that
/// should be moving. The result is always one of the two exits the state
/// machine allows from `emergency`.
TripStatus emergencyResolutionResumeStatus(Object? statusBeforeEmergency) {
  return switch (TripStatusX.tryParse(statusBeforeEmergency)) {
    TripStatus.active => TripStatus.active,
    TripStatus.paused => TripStatus.paused,
    _ => TripStatus.active,
  };
}
