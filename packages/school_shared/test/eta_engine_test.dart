import 'package:school_shared/school_shared.dart';
import 'package:test/test.dart';

void main() {
  final school = TripStopPoint(
    stopId: '__school__',
    latitude: 30.10,
    longitude: 31.10,
    isCompleted: false,
    isSchool: true,
  );

  TripStopPoint student(String id, double lat, double lng, {bool completed = false}) =>
      TripStopPoint(stopId: id, latitude: lat, longitude: lng, isCompleted: completed);

  group('computeTripEta', () {
    test('reports noRemainingStops for an empty stop order', () {
      final eta = computeTripEta(tripStatus: TripStatus.active, stopOrder: const []);
      expect(eta.unavailableReason, EtaUnavailableReason.noRemainingStops);
      expect(eta.hasEta, isFalse);
    });

    test('reports allStopsCompleted once every stop is done', () {
      final eta = computeTripEta(
        tripStatus: TripStatus.active,
        stopOrder: [student('s1', 30.0, 31.0, completed: true), school],
      );
      // The school is still where the bus drives next, but it is not a
      // stop the driver services, so it is not in the count a human reads:
      // every child on this run is done.
      expect(eta.stopsRemaining, 0);
      expect(eta.nextStopId, '__school__');
    });

    test('unavailable with tripNotActive when trip is not active', () {
      final eta = computeTripEta(
        tripStatus: TripStatus.paused,
        stopOrder: [student('s1', 30.0, 31.0), school],
        busLatitude: 30.0,
        busLongitude: 31.0,
      );
      expect(eta.unavailableReason, EtaUnavailableReason.tripNotActive);
      expect(eta.hasEta, isFalse);
    });

    test('unavailable with noGpsSignal when the bus has no live position', () {
      final eta = computeTripEta(
        tripStatus: TripStatus.active,
        stopOrder: [student('s1', 30.0, 31.0), school],
      );
      expect(eta.unavailableReason, EtaUnavailableReason.noGpsSignal);
    });

    test('unavailable with staleGps when the last fix is too old', () {
      final now = DateTime(2026, 1, 1, 12, 0);
      final eta = computeTripEta(
        tripStatus: TripStatus.active,
        stopOrder: [student('s1', 30.0, 31.0), school],
        busLatitude: 30.0,
        busLongitude: 31.0,
        busPositionUpdatedAt: now.subtract(const Duration(minutes: 10)),
        now: now,
      );
      expect(eta.unavailableReason, EtaUnavailableReason.staleGps);
    });

    test('computes a real ETA and distance to the next stop when everything is available', () {
      final now = DateTime(2026, 1, 1, 12, 0);
      final eta = computeTripEta(
        tripStatus: TripStatus.active,
        stopOrder: [student('s1', 30.001, 31.0), school],
        busLatitude: 30.0,
        busLongitude: 31.0,
        busSpeedMetersPerSecond: 10,
        busPositionUpdatedAt: now,
        now: now,
      );
      expect(eta.hasEta, isTrue);
      expect(eta.nextStopId, 's1');
      expect(eta.distanceToNextStopMeters, greaterThan(0));
      expect(eta.etaToNextStop, isNotNull);
      expect(eta.unavailableReason, isNull);
    });

    test('falls back to a floor speed when reported speed is near zero (stopped at a light)', () {
      final now = DateTime(2026, 1, 1, 12, 0);
      final etaWithZeroSpeed = computeTripEta(
        tripStatus: TripStatus.active,
        stopOrder: [student('s1', 30.001, 31.0), school],
        busLatitude: 30.0,
        busLongitude: 31.0,
        busSpeedMetersPerSecond: 0,
        busPositionUpdatedAt: now,
        now: now,
      );
      // A zero speed must never produce an infinite/unavailable ETA — the
      // fallback speed keeps this a real, finite number.
      expect(etaWithZeroSpeed.hasEta, isTrue);
    });

    test('does not surface an absurd ETA for a leg beyond the reliable cap', () {
      final now = DateTime(2026, 1, 1, 12, 0);
      // ~1100km away at a slow reported speed -> a multi-day ETA, which
      // must be suppressed rather than shown as a real number.
      final eta = computeTripEta(
        tripStatus: TripStatus.active,
        stopOrder: [student('far', 40.0, 31.0), school],
        busLatitude: 30.0,
        busLongitude: 31.0,
        busSpeedMetersPerSecond: 2,
        busPositionUpdatedAt: now,
        now: now,
      );
      expect(eta.etaToNextStop, isNull);
      expect(eta.unavailableReason, isNotNull);
    });

    test('route progress counts children, not the school gate', () {
      final eta = computeTripEta(
        tripStatus: TripStatus.completed,
        stopOrder: [
          student('s1', 30.0, 31.0, completed: true),
          student('s2', 30.0, 31.0, completed: true),
          school,
        ],
      );
      expect(eta.stopsCompleted, 2);
      // Both children are accounted for, so the run reads as finished. The
      // school used to sit in the denominator and hold this at 2/3 for the
      // whole drive back to the gate.
      expect(eta.routeProgressFraction, closeTo(1.0, 0.001));
    });

    test('a bus parked exactly on the school reads 0 m to it, even with a route polyline', () {
      // Regression (note 36): "Next stop · School — 38 m away" while the
      // bus sat exactly on the school pin. The routed distance snapped
      // both ends onto the nearest road vertex ~19 m away and counted the
      // detour twice. The ETA must read zero here, not the snap detour.
      final now = DateTime(2026, 1, 1, 12, 0);
      final eta = computeTripEta(
        tripStatus: TripStatus.active,
        stopOrder: [school],
        busLatitude: 30.10,
        busLongitude: 31.10,
        busSpeedMetersPerSecond: 0,
        busPositionUpdatedAt: now,
        routePolyline: const [
          (lat: 30.10017, lng: 31.10),
          (lat: 30.101, lng: 31.101),
        ],
        now: now,
      );
      expect(eta.nextStopId, '__school__');
      expect(eta.distanceToNextStopMeters, closeTo(0, 0.001));
      expect(eta.etaToNextStop, Duration.zero);
    });

    group('the school is never counted as a stop', () {
      test('one child aboard out of eight leaves seven, not eight', () {
        final eta = computeTripEta(
          tripStatus: TripStatus.active,
          stopOrder: [
            student('s1', 30.00, 31.00, completed: true),
            for (var i = 2; i <= 8; i++) student('s$i', 30.0 + i / 100, 31.0),
            school,
          ],
          busLatitude: 30.0,
          busLongitude: 31.0,
        );
        expect(eta.stopsCompleted, 1);
        expect(eta.stopsRemaining, 7);
      });

      test('a run with nothing but the school has no stops at all', () {
        final eta = computeTripEta(
          tripStatus: TripStatus.active,
          stopOrder: [school],
          busLatitude: 30.0,
          busLongitude: 31.0,
        );
        expect(eta.stopsCompleted, 0);
        expect(eta.stopsRemaining, 0);
        expect(eta.routeProgressFraction, 0);
        // …but the bus is still driving there, so an ETA is still given.
        expect(eta.nextStopId, '__school__');
      });

      test('completed and remaining always add up to the children', () {
        final eta = computeTripEta(
          tripStatus: TripStatus.active,
          stopOrder: [
            student('s1', 30.01, 31.0, completed: true),
            student('s2', 30.02, 31.0, completed: true),
            student('s3', 30.03, 31.0),
            school,
          ],
          busLatitude: 30.0,
          busLongitude: 31.0,
        );
        expect(eta.stopsCompleted + eta.stopsRemaining, 3);
      });
    });
  });

  // Note 9: fix age has one shared definition (positionAge/isPositionStale)
  // that the home card and the tracking detail both read, so the two can
  // never disagree about "old or new" again.
  group('positionAge / isPositionStale', () {
    final now = DateTime(2026, 1, 1, 12, 0);

    test('reports null age and not-stale when there is no position at all', () {
      expect(positionAge(null, now: now), isNull);
      expect(isPositionStale(null, now: now), isFalse);
    });

    test('a fresh fix is not stale', () {
      final updatedAt = now.subtract(const Duration(minutes: 1));
      expect(positionAge(updatedAt, now: now), const Duration(minutes: 1));
      expect(isPositionStale(updatedAt, now: now), isFalse);
    });

    test('a fix exactly at the threshold is not stale yet', () {
      final updatedAt = now.subtract(staleGpsThreshold);
      expect(isPositionStale(updatedAt, now: now), isFalse);
    });

    test('a fix one second past the threshold is stale', () {
      final updatedAt = now.subtract(staleGpsThreshold + const Duration(seconds: 1));
      expect(isPositionStale(updatedAt, now: now), isTrue);
    });

    test('computeTripEta and isPositionStale agree at the same instant', () {
      // The card and the detail both feed the same timestamp through the
      // same helper — if this ever diverges, one of them is doing its own
      // arithmetic again.
      final updatedAt = now.subtract(const Duration(minutes: 10));
      final eta = computeTripEta(
        tripStatus: TripStatus.active,
        stopOrder: [student('s1', 30.001, 31.0), school],
        busLatitude: 30.0,
        busLongitude: 31.0,
        busPositionUpdatedAt: updatedAt,
        now: now,
      );
      expect(isPositionStale(updatedAt, now: now), isTrue);
      expect(eta.unavailableReason, EtaUnavailableReason.staleGps);
      expect(eta.hasEta, isFalse);
    });
  });
}
