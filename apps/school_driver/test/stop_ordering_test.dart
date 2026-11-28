import 'package:flutter_test/flutter_test.dart';
import 'package:school_driver/features/trips/domain/stop_ordering.dart';

// The 27 November test's own stops (notes 14 and 15): عمر and سارة share
// ميدان النافورة, يوسف is at الهضبة الوسطى, and the school gate is where
// the return run starts.
const _hadaba = (latitude: 30.01842, longitude: 31.29876);
const _school = (latitude: 30.01946, longitude: 31.30374);

const _omar = (id: 'omar', latitude: 30.02160, longitude: 31.30335);
const _sara = (id: 'sara', latitude: 30.02160, longitude: 31.30335);
const _youssef = (id: 'youssef', latitude: 30.01842, longitude: 31.29876);

void main() {
  group('nearestNeighborStopOrder', () {
    test('should keep siblings at the same point together (note 14)', () {
      // The 27 November outbound order split them: عمر، يوسف، سارة.
      final order = nearestNeighborStopOrder(
        startLat: _school.latitude,
        startLng: _school.longitude,
        students: [_omar, _youssef, _sara],
      );

      expect(order, ['omar', 'sara', 'youssef']);
    });

    test('should order by nearest point from the bus position (note 15)', () {
      // Bus broadcasting next to يوسف's point: he is first, and عمر/سارة
      // still board together at theirs.
      final order = nearestNeighborStopOrder(
        startLat: _hadaba.latitude,
        startLng: _hadaba.longitude,
        students: [_omar, _youssef, _sara],
      );

      expect(order, ['youssef', 'omar', 'sara']);
    });

    test('should keep route order inside one point', () {
      final order = nearestNeighborStopOrder(
        startLat: _school.latitude,
        startLng: _school.longitude,
        students: [_sara, _omar],
      );

      expect(order, ['sara', 'omar']);
    });

    test('should break an exact distance tie by route order', () {
      const east = (id: 'east', latitude: 0.01, longitude: 0.0);
      const west = (id: 'west', latitude: -0.01, longitude: 0.0);
      final order = nearestNeighborStopOrder(
        startLat: 0,
        startLng: 0,
        students: [west, east],
      );

      expect(order, ['west', 'east']);
    });

    test('should return an empty order when there are no students', () {
      expect(
        nearestNeighborStopOrder(
          startLat: _school.latitude,
          startLng: _school.longitude,
          students: const [],
        ),
        isEmpty,
      );
    });
  });

  group('buildStopOrder', () {
    test('should use nearest-neighbor when a start position is known', () {
      final built = buildStopOrder(
        students: [_omar, _youssef, _sara],
        startPosition: _school,
      );

      expect(built.usedFallback, isFalse);
      expect(built.studentOrder, ['omar', 'sara', 'youssef']);
    });

    test('should fall back to route order with no start position', () {
      final built = buildStopOrder(
        students: [_omar, _youssef, _sara],
        startPosition: null,
      );

      expect(built.usedFallback, isTrue);
      expect(built.studentOrder, ['omar', 'youssef', 'sara']);
    });

    test('should prefer the last-known bus position over the school', () {
      // Same students, two candidate starts: the bus is at يوسف's point,
      // the school is nearer عمر/سارة's. The order must follow the bus.
      final fromBus = buildStopOrder(
        students: [_omar, _youssef, _sara],
        startPosition: _hadaba,
      );
      final fromSchool = buildStopOrder(
        students: [_omar, _youssef, _sara],
        startPosition: _school,
      );

      expect(fromBus.studentOrder, ['youssef', 'omar', 'sara']);
      expect(fromSchool.studentOrder, ['omar', 'sara', 'youssef']);
    });

    test('should not report a fallback for an empty roster', () {
      final built = buildStopOrder(students: const [], startPosition: null);

      expect(built.usedFallback, isFalse);
      expect(built.studentOrder, isEmpty);
    });
  });

  group('returnTripStartPosition', () {
    test('should prefer the last-known bus position over the school', () {
      expect(
        returnTripStartPosition(
          lastKnownBusPosition: _hadaba,
          schoolPosition: _school,
        ),
        _hadaba,
      );
    });

    test('should use the school when the bus never broadcast', () {
      expect(
        returnTripStartPosition(
          lastKnownBusPosition: null,
          schoolPosition: _school,
        ),
        _school,
      );
    });

    test('should return null when there is no position at all', () {
      expect(
        returnTripStartPosition(
          lastKnownBusPosition: null,
          schoolPosition: null,
        ),
        isNull,
      );
    });
  });
}
