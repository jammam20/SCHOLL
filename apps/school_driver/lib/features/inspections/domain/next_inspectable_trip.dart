import 'package:school_shared/school_shared.dart';

/// The trip a pre-trip inspection opened from the driver profile belongs
/// to (27 November test, note 25): the earliest trip that has not started
/// yet — scheduled, or stuck in starting. A trip already running, finished
/// or cancelled has its own inspection moment (the start flow, or none),
/// so it is never the profile's answer. Null when the driver has nothing
/// coming up.
SchoolTrip? nextTripForPreInspection(List<SchoolTrip> trips) {
  final candidates = trips
      .where(
        (trip) =>
            trip.status == TripStatus.scheduled ||
            trip.status == TripStatus.starting,
      )
      .toList();
  if (candidates.isEmpty) return null;
  candidates.sort((a, b) => a.scheduledAt.compareTo(b.scheduledAt));
  return candidates.first;
}
