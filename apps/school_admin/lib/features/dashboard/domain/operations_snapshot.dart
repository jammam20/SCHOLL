import 'package:school_shared/school_shared.dart';

/// Today's operational picture, derived purely from records already read.
///
/// "On the road" has a deliberately narrow meaning here (27 November
/// test, note 13): a trip counts only while it is `active` or `paused`
/// **and** the bus is actually broadcasting its live position — a trip
/// stuck in `starting` with no broadcast yet is not on the road, and
/// neither is an active trip whose tracking never started. Which trips
/// are broadcasting comes from the RTDB live-position node (see
/// OpsTrackingRepository), not from the trip document, so the caller
/// passes it in as [broadcastingTripIds]; everything else in this
/// snapshot is computed from the Firestore records alone.
///
/// Trips that are live but not "on the road" by that rule (`starting`,
/// `emergency`) still count toward boarding figures and the emergency
/// counter — children on a bus in an emergency are still on the bus.
class OperationsSnapshot {
  const OperationsSnapshot({
    required this.totalBuses,
    required this.activeBuses,
    required this.busesOnRoad,
    required this.busesInEmergency,
    required this.notStarted,
    required this.likelyDelayed,
    required this.completedToday,
    required this.expectedStudents,
    required this.boardedStudents,
    required this.droppedOffStudents,
    required this.absentStudents,
    required this.onTimeRate,
    required this.busesWithExpiringDocs,
  });

  /// A scheduled trip is treated as "likely delayed" once it is more than
  /// [tripLateGrace] past its scheduled time without having started. It is
  /// a heuristic, and is labelled as one in the UI — the system records no
  /// authoritative "this trip is late" flag.
  ///
  /// The rule itself lives once in the shared package
  /// ([isTripLikelyDelayed] — the driver and admin trip cards show the
  /// same "Late" badge from it), so this count and those badges can never
  /// disagree about what "late" means.
  static const delayGrace = tripLateGrace;

  factory OperationsSnapshot.from({
    required List<SchoolTrip> trips,
    required Map<String, Map<String, dynamic>> tripDocs,
    required List<Student> students,
    required List<SchoolBus> buses,
    Set<String> broadcastingTripIds = const {},
  }) {
    final now = DateTime.now();
    bool isToday(DateTime date) =>
        date.year == now.year && date.month == now.month && date.day == now.day;

    final todaysTrips = trips
        .where((trip) => isToday(trip.scheduledAt))
        .toList();

    // Live in the loose sense: the bus has left the depot in some form,
    // so its children count as boarded/dropped and its emergency (if any)
    // counts — even when the trip itself is not "on the road" below.
    final liveTrips = todaysTrips
        .where(
          (trip) =>
              trip.status == TripStatus.active ||
              trip.status == TripStatus.starting ||
              trip.status == TripStatus.paused ||
              trip.status == TripStatus.emergency,
        )
        .toList();

    // On the road in the strict sense (note 13): moving or paused
    // mid-route, with a live broadcast proving the bus is actually out.
    // `starting` never counts — the driver may still be fighting the
    // location permission — and an active trip with no broadcast does
    // not count either.
    final onRoad = todaysTrips
        .where(
          (trip) =>
              (trip.status == TripStatus.active ||
                  trip.status == TripStatus.paused) &&
              broadcastingTripIds.contains(trip.id),
        )
        .toList();

    final notStarted = todaysTrips
        .where((trip) => trip.status == TripStatus.scheduled)
        .toList();

    final delayed = notStarted
        .where(
          (trip) => isTripLikelyDelayed(
            status: trip.status,
            scheduledAt: trip.scheduledAt,
            now: now,
          ),
        )
        .length;

    final completed = todaysTrips
        .where((trip) => trip.status == TripStatus.completed)
        .toList();

    // Boarding counts come from the live trip documents' own arrays, which
    // is the only place this state exists.
    final boarded = <String>{};
    final droppedOff = <String>{};
    for (final trip in [...liveTrips, ...completed]) {
      final data = tripDocs[trip.id];
      if (data == null) continue;
      boarded.addAll(
        List<String>.from(data['boardedStudents'] as List? ?? const []),
      );
      droppedOff.addAll(
        List<String>.from(data['droppedOffStudents'] as List? ?? const []),
      );
    }

    final activeStudents = students
        .where((student) => student.isActive && student.approved)
        .toList();
    final absent = activeStudents.where((s) => s.isAbsentToday).length;

    // "Expected" = active, approved, assigned to a route, and not marked
    // absent today. A student with no route rides no trip, so counting
    // them as expected would overstate every boarding figure.
    final expected = activeStudents
        .where(
          (student) =>
              !student.isAbsentToday &&
              student.routeId != null &&
              student.routeId!.isNotEmpty,
        )
        .length;

    final startedToday = completed
        .where((trip) => trip.startedAt != null)
        .toList();
    final onTime = startedToday
        .where(
          (trip) =>
              trip.startedAt!.difference(trip.scheduledAt) <=
              const Duration(minutes: 10),
        )
        .length;

    return OperationsSnapshot(
      totalBuses: buses.length,
      activeBuses: buses.where((bus) => bus.isActive).length,
      busesOnRoad: onRoad.length,
      busesInEmergency: liveTrips
          .where((trip) => trip.status == TripStatus.emergency)
          .length,
      notStarted: notStarted.length,
      likelyDelayed: delayed,
      completedToday: completed.length,
      expectedStudents: expected,
      boardedStudents: boarded.length,
      droppedOffStudents: droppedOff.length,
      absentStudents: absent,
      onTimeRate: startedToday.isEmpty ? null : onTime / startedToday.length,
      busesWithExpiringDocs: buses
          .where((bus) => bus.hasExpiringDocuments(now))
          .length,
    );
  }

  final int totalBuses;
  final int activeBuses;
  final int busesOnRoad;
  final int busesInEmergency;
  final int notStarted;
  final int likelyDelayed;
  final int completedToday;
  final int expectedStudents;
  final int boardedStudents;
  final int droppedOffStudents;
  final int absentStudents;

  /// Null when no trip has both started and completed today — genuinely
  /// unknown, not 0%.
  final double? onTimeRate;
  final int busesWithExpiringDocs;

  /// Expected students who are neither boarded nor already dropped off.
  int get pendingStudents {
    final handled = boardedStudents;
    final pending = expectedStudents - handled;
    return pending < 0 ? 0 : pending;
  }
}
