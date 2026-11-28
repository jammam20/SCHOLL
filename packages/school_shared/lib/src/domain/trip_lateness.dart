import '../enums/trip_status.dart';

/// How far past its scheduled time a still-scheduled trip must be before
/// it reads as late — the same rule the admin dashboard's "likely delayed"
/// counter already used (27 November test, note 26), now shared so the
/// driver and admin trip cards show the same "Late" badge the counter
/// counts. It stays a heuristic: the system records no authoritative
/// "this trip is late" flag, only that nobody has started it this long
/// after its time.
const tripLateGrace = Duration(minutes: 10);

/// Whether a trip that has not started yet is late: still `scheduled` and
/// more than [tripLateGrace] past its [scheduledAt]. Any other status —
/// started, finished, cancelled — is never late, however old its scheduled
/// time is.
bool isTripLikelyDelayed({
  required TripStatus status,
  required DateTime scheduledAt,
  DateTime? now,
}) {
  if (status != TripStatus.scheduled) return false;
  return (now ?? DateTime.now()).difference(scheduledAt) > tripLateGrace;
}
