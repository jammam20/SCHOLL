import 'package:school_shared/school_shared.dart';
import 'package:test/test.dart';

void main() {
  group('haversineMeters', () {
    test('is zero for the same point', () {
      expect(haversineMeters(30.0444, 31.2357, 30.0444, 31.2357), 0);
    });

    test('is symmetric', () {
      final a = haversineMeters(30.0444, 31.2357, 31.2001, 29.9187);
      final b = haversineMeters(31.2001, 29.9187, 30.0444, 31.2357);
      expect(a, closeTo(b, 0.0001));
    });

    test('matches a known Cairo-to-Alexandria-ish distance order of magnitude', () {
      // Roughly 180km apart — not asserting an exact figure, just that the
      // great-circle formula is producing a physically sane distance rather
      // than, say, a degrees-as-meters bug.
      final meters = haversineMeters(30.0444, 31.2357, 31.2001, 29.9187);
      expect(meters, greaterThan(150000));
      expect(meters, lessThan(210000));
    });
  });

  group('isValidLatLng', () {
    test('accepts real-world coordinates', () {
      expect(isValidLatLng(30.0444, 31.2357), isTrue);
      expect(isValidLatLng(-33.8688, 151.2093), isTrue);
    });

    test('accepts the exact boundary values', () {
      expect(isValidLatLng(90, 180), isTrue);
      expect(isValidLatLng(-90, -180), isTrue);
      expect(isValidLatLng(0, 0), isTrue);
    });

    test('rejects an out-of-range latitude', () {
      expect(isValidLatLng(90.1, 0), isFalse);
      expect(isValidLatLng(-90.1, 0), isFalse);
    });

    test('rejects an out-of-range longitude', () {
      expect(isValidLatLng(0, 180.1), isFalse);
      expect(isValidLatLng(0, -180.1), isFalse);
    });

    test('rejects a swapped lat/lng that happens to be out of range', () {
      // A common bug shape: passing (longitude, latitude) by mistake.
      expect(isValidLatLng(151.2093, -33.8688), isFalse);
    });
  });

  group('routeDistanceMeters / currentLegRoute', () {
    // The school pin from the 27 Nov 2026 test (Mokattam) and a road
    // polyline whose nearest vertex sits ~19 m from it — the road
    // centreline, not the gate — which is exactly what a Directions
    // polyline looks like at a school entrance.
    const school = (lat: 30.01946, lng: 31.30374);
    final nearVertex = (lat: school.lat + 0.00017, lng: school.lng);
    // Deliberately off the straight north-south line, so a leg that
    // threads through both vertices reads longer than the straight line.
    final farVertex = (lat: school.lat + 0.001, lng: school.lng + 0.001);
    final route = [nearVertex, farVertex];

    test('is zero when the bus is exactly on its destination, even with a route', () {
      // Regression (note 36): the driver screen read "School — 38 m away"
      // while the bus sat exactly on the school pin. Both ends snapped to
      // the same road vertex ~19 m away and the detour there and back got
      // counted twice (2 x ~19 m). A zero-length leg must measure zero.
      expect(routeDistanceMeters(route, school, school), closeTo(0, 0.001));
      expect(currentLegRoute(route, school, school), [school, school]);
    });

    test('does not inflate a short leg whose ends share one snap vertex', () {
      // Bus 10 m short of the school: both ends snap to the same vertex,
      // so the leg must read ~10 m (the straight line), not bus-to-vertex
      // plus vertex-to-school (~48 m before the fix).
      final bus = (lat: school.lat - 0.00009, lng: school.lng);
      final straight = haversineMeters(
        bus.lat,
        bus.lng,
        school.lat,
        school.lng,
      );
      expect(straight, greaterThan(5));
      expect(routeDistanceMeters(route, bus, school), closeTo(straight, 0.5));
    });

    test('still follows the road when the ends snap to different vertices', () {
      // Ends on opposite sides of the polyline: the leg must thread
      // through the vertices between them, so it reads longer than the
      // straight line, not the straight line itself.
      final from = (lat: school.lat - 0.0005, lng: school.lng);
      final to = (lat: school.lat + 0.002, lng: school.lng);
      final straight = haversineMeters(from.lat, from.lng, to.lat, to.lng);
      final routed = routeDistanceMeters(route, from, to);
      expect(routed, greaterThan(straight));
      expect(currentLegRoute(route, from, to).length, greaterThan(2));
    });
  });
}
