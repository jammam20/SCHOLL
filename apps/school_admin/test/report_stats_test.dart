import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/features/reports/domain/report_stats.dart';
import 'package:school_shared/school_shared.dart';

final _scheduled = DateTime(2026, 11, 27, 21, 18);

SchoolTrip _trip({
  required String id,
  required TripStatus status,
  DateTime? startedAt,
  DateTime? completedAt,
}) => SchoolTrip(
  id: id,
  schoolId: 'school-1',
  routeId: 'route-1',
  busId: 'bus-1',
  driverId: 'driver-1',
  status: status,
  scheduledAt: _scheduled,
  startedAt: startedAt,
  completedAt: completedAt,
);

void main() {
  group('computeReportStats (note 35)', () {
    test('should report figures from the first completed trip', () {
      // The 27 November second trip: started on time, 19 minutes long.
      final stats = computeReportStats([
        _trip(
          id: 't1',
          status: TripStatus.completed,
          startedAt: _scheduled.add(const Duration(minutes: 5)),
          completedAt: _scheduled.add(const Duration(minutes: 24)),
        ),
      ]);

      expect(stats.completionRate, 1.0);
      expect(stats.onTimeRate, 1.0);
      expect(stats.avgDuration, const Duration(minutes: 19));
    });

    test('should still count completion without timestamps', () {
      // A completed trip that never got a startedAt (note 35's first
      // trip): completion is provable, on-time and duration are not.
      final stats = computeReportStats([
        _trip(
          id: 't1',
          status: TripStatus.completed,
          completedAt: _scheduled.add(const Duration(minutes: 60)),
        ),
      ]);

      expect(stats.completionRate, 1.0);
      expect(stats.onTimeRate, isNull);
      expect(stats.avgDuration, isNull);
    });

    test('should report nothing when no trip finished', () {
      final stats = computeReportStats([
        _trip(id: 't1', status: TripStatus.scheduled),
      ]);

      expect(stats.completionRate, isNull);
      expect(stats.onTimeRate, isNull);
      expect(stats.avgDuration, isNull);
    });

    test('should mark a late start as not on time', () {
      final stats = computeReportStats([
        _trip(
          id: 't1',
          status: TripStatus.completed,
          startedAt: _scheduled.add(const Duration(minutes: 25)),
          completedAt: _scheduled.add(const Duration(minutes: 45)),
        ),
      ]);

      expect(stats.onTimeRate, 0.0);
      expect(stats.avgDuration, const Duration(minutes: 20));
    });

    test('should average duration across completed trips', () {
      final stats = computeReportStats([
        _trip(
          id: 't1',
          status: TripStatus.completed,
          startedAt: _scheduled,
          completedAt: _scheduled.add(const Duration(minutes: 19)),
        ),
        _trip(
          id: 't2',
          status: TripStatus.completed,
          startedAt: _scheduled,
          completedAt: _scheduled.add(const Duration(minutes: 21)),
        ),
      ]);

      expect(stats.completionRate, 1.0);
      expect(stats.onTimeRate, 1.0);
      expect(stats.avgDuration, const Duration(minutes: 20));
    });

    test('should count a cancelled trip against completion only', () {
      final stats = computeReportStats([
        _trip(
          id: 't1',
          status: TripStatus.completed,
          startedAt: _scheduled,
          completedAt: _scheduled.add(const Duration(minutes: 19)),
        ),
        _trip(id: 't2', status: TripStatus.cancelled),
      ]);

      expect(stats.completionRate, 0.5);
      expect(stats.onTimeRate, 1.0);
      expect(stats.avgDuration, const Duration(minutes: 19));
    });
  });
}
