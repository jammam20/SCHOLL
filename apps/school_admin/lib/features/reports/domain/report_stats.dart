import 'package:school_shared/school_shared.dart';

/// The headline trip-performance figures on the Reports tab, computed
/// purely from the trips in range — extracted from the tab itself so the
/// arithmetic is unit-testable without a widget.
///
/// A figure is null (shown as "—") only when it is genuinely unknowable:
/// no finished trip yet for completion rate, no completed trip carrying
/// a real `startedAt` for on-time rate, no completed trip carrying both
/// timestamps for average duration. A single completed trip with its
/// timestamps is enough for all three — the 27 November test showed
/// "—" after the first completed trip only because that trip had reached
/// `active` through a data-layer patch that never stamped `startedAt`
/// (the only writer is the driver app's start path — see
/// TripsRepository.updateStatus, which now stamps it on every
/// transition to `active`). The query behind this (`scheduledAt` range,
/// single field) already returned the trip — completion rate proved it —
/// so no composite index is involved.
class ReportStats {
  const ReportStats({
    required this.completionRate,
    required this.onTimeRate,
    required this.avgDuration,
  });

  /// Completed / (completed + cancelled). Null when nothing finished.
  final double? completionRate;

  /// Started within the grace period / started. Null when no completed
  /// trip carries a `startedAt`.
  final double? onTimeRate;

  /// Mean `completedAt - startedAt` over completed trips carrying both
  /// timestamps. Null when no completed trip carries both.
  final Duration? avgDuration;
}

/// A trip counts as on time when it started no more than this after its
/// scheduled time — the same grace the control centre and the per-driver
/// performance figures use.
const reportOnTimeGrace = Duration(minutes: 10);

ReportStats computeReportStats(List<SchoolTrip> trips) {
  final completed = trips
      .where((trip) => trip.status == TripStatus.completed)
      .toList();
  final cancelled = trips
      .where((trip) => trip.status == TripStatus.cancelled)
      .length;

  return ReportStats(
    completionRate: _completionRate(
      completed: completed.length,
      cancelled: cancelled,
    ),
    onTimeRate: _onTimeRate(completed),
    avgDuration: _averageDuration(completed),
  );
}

double? _completionRate({required int completed, required int cancelled}) {
  final finished = completed + cancelled;
  return finished == 0 ? null : completed / finished;
}

double? _onTimeRate(List<SchoolTrip> completed) {
  final withStart = completed.where((trip) => trip.startedAt != null).toList();
  if (withStart.isEmpty) return null;
  final onTime = withStart
      .where(
        (trip) =>
            trip.startedAt!.difference(trip.scheduledAt) <= reportOnTimeGrace,
      )
      .length;
  return onTime / withStart.length;
}

Duration? _averageDuration(List<SchoolTrip> completed) {
  final durations = completed
      .where((trip) => trip.startedAt != null && trip.completedAt != null)
      .map((trip) => trip.completedAt!.difference(trip.startedAt!))
      .toList();
  if (durations.isEmpty) return null;
  return Duration(
    seconds:
        durations.fold<int>(0, (total, d) => total + d.inSeconds) ~/
        durations.length,
  );
}
