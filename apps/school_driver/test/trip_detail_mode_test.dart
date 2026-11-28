import 'package:flutter_test/flutter_test.dart';
import 'package:school_driver/features/inspections/domain/next_inspectable_trip.dart';
import 'package:school_driver/features/trips/domain/trip_detail_mode.dart';
import 'package:school_shared/school_shared.dart';

SchoolTrip _trip({
  required String id,
  required TripStatus status,
  required DateTime scheduledAt,
}) => SchoolTrip(
  id: id,
  schoolId: 'school-1',
  routeId: 'route-1',
  busId: 'bus-1',
  driverId: 'driver-1',
  status: status,
  scheduledAt: scheduledAt,
);

void main() {
  group('tripDetailStopOrderMode (notes 21, 24)', () {
    test('should plan stops for a scheduled trip', () {
      expect(
        tripDetailStopOrderMode(TripStatus.scheduled),
        TripDetailStopOrderMode.planned,
      );
    });

    test('should show the live order while the trip is running', () {
      for (final status in [
        TripStatus.starting,
        TripStatus.active,
        TripStatus.paused,
        TripStatus.emergency,
      ]) {
        expect(
          tripDetailStopOrderMode(status),
          TripDetailStopOrderMode.live,
          reason: '$status must show the live order',
        );
      }
    });

    test('should show a read-only record once the trip is over', () {
      for (final status in [TripStatus.completed, TripStatus.cancelled]) {
        expect(
          tripDetailStopOrderMode(status),
          TripDetailStopOrderMode.readOnly,
          reason: '$status must show the finished record',
        );
      }
    });
  });

  group('nextTripForPreInspection (note 25)', () {
    test('should pick the earliest scheduled trip', () {
      final later = _trip(
        id: 'later',
        status: TripStatus.scheduled,
        scheduledAt: DateTime(2026, 11, 28, 15, 0),
      );
      final earlier = _trip(
        id: 'earlier',
        status: TripStatus.scheduled,
        scheduledAt: DateTime(2026, 11, 28, 7, 30),
      );
      expect(nextTripForPreInspection([later, earlier])?.id, 'earlier');
    });

    test('should include a trip stuck in starting', () {
      final starting = _trip(
        id: 'starting',
        status: TripStatus.starting,
        scheduledAt: DateTime(2026, 11, 28, 7, 30),
      );
      expect(nextTripForPreInspection([starting])?.id, 'starting');
    });

    test('should skip running, finished and cancelled trips', () {
      final trips = [
        _trip(
          id: 'active',
          status: TripStatus.active,
          scheduledAt: DateTime(2026, 11, 28, 7, 0),
        ),
        _trip(
          id: 'completed',
          status: TripStatus.completed,
          scheduledAt: DateTime(2026, 11, 28, 6, 0),
        ),
        _trip(
          id: 'cancelled',
          status: TripStatus.cancelled,
          scheduledAt: DateTime(2026, 11, 28, 5, 0),
        ),
      ];
      expect(nextTripForPreInspection(trips), isNull);
    });

    test('should return null when the driver has no trips at all', () {
      expect(nextTripForPreInspection(const []), isNull);
    });
  });
}
