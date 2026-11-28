import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/features/dashboard/domain/operations_snapshot.dart';
import 'package:school_shared/school_shared.dart';

final _now = DateTime.now();
final _scheduled = DateTime(_now.year, _now.month, _now.day, 7, 30);

SchoolTrip _trip({
  required String id,
  required TripStatus status,
  DateTime? scheduledAt,
}) => SchoolTrip(
  id: id,
  schoolId: 'school-1',
  routeId: 'route-1',
  busId: 'bus-1',
  driverId: 'driver-1',
  status: status,
  scheduledAt: scheduledAt ?? _scheduled,
);

Student _student({required String id, String? routeId}) => Student(
  id: id,
  schoolId: 'school-1',
  name: id,
  isActive: true,
  routeId: routeId,
);

SchoolBus _bus({required String id}) => SchoolBus(
  id: id,
  schoolId: 'school-1',
  name: id,
  plateNumber: 'TEST-$id',
  isActive: true,
);

OperationsSnapshot _snapshot({
  required List<SchoolTrip> trips,
  Map<String, Map<String, dynamic>> tripDocs = const {},
  Set<String> broadcastingTripIds = const {},
}) => OperationsSnapshot.from(
  trips: trips,
  tripDocs: tripDocs,
  students: [_student(id: 's1', routeId: 'route-1')],
  buses: [_bus(id: 'bus-1')],
  broadcastingTripIds: broadcastingTripIds,
);

void main() {
  group('OperationsSnapshot busesOnRoad (note 13)', () {
    test('should count an active trip only while it is broadcasting', () {
      final trip = _trip(id: 't1', status: TripStatus.active);

      expect(
        _snapshot(trips: [trip], broadcastingTripIds: {'t1'}).busesOnRoad,
        1,
      );
      expect(_snapshot(trips: [trip]).busesOnRoad, 0);
    });

    test('should count a paused trip only while it is broadcasting', () {
      final trip = _trip(id: 't1', status: TripStatus.paused);

      expect(
        _snapshot(trips: [trip], broadcastingTripIds: {'t1'}).busesOnRoad,
        1,
      );
      expect(_snapshot(trips: [trip]).busesOnRoad, 0);
    });

    test('should never count a starting trip, even while broadcasting', () {
      // The 27 November run: the dashboard showed 1 while the driver and
      // the parents all said no broadcast had started.
      final trip = _trip(id: 't1', status: TripStatus.starting);

      expect(
        _snapshot(trips: [trip], broadcastingTripIds: {'t1'}).busesOnRoad,
        0,
      );
    });

    test('should never count an emergency trip as on the road', () {
      final trip = _trip(id: 't1', status: TripStatus.emergency);
      final snapshot = _snapshot(trips: [trip], broadcastingTripIds: {'t1'});

      expect(snapshot.busesOnRoad, 0);
      expect(snapshot.busesInEmergency, 1);
    });

    test('should never count scheduled, completed or cancelled trips', () {
      for (final status in [
        TripStatus.scheduled,
        TripStatus.completed,
        TripStatus.cancelled,
      ]) {
        final snapshot = _snapshot(
          trips: [_trip(id: 't1', status: status)],
          broadcastingTripIds: {'t1'},
        );
        expect(
          snapshot.busesOnRoad,
          0,
          reason: '$status should not count as on the road',
        );
      }
    });

    test('should ignore broadcasts from other trips', () {
      final trip = _trip(id: 't1', status: TripStatus.active);

      expect(
        _snapshot(trips: [trip], broadcastingTripIds: {'other'}).busesOnRoad,
        0,
      );
    });

    test('should ignore trips from other days', () {
      final trip = _trip(
        id: 't1',
        status: TripStatus.active,
        scheduledAt: _scheduled.subtract(const Duration(days: 1)),
      );

      expect(
        _snapshot(trips: [trip], broadcastingTripIds: {'t1'}).busesOnRoad,
        0,
      );
    });
  });

  group('OperationsSnapshot boarding counts', () {
    test('should still count boarded students on starting/emergency trips', () {
      final snapshot = _snapshot(
        trips: [
          _trip(id: 'starting', status: TripStatus.starting),
          _trip(id: 'emergency', status: TripStatus.emergency),
        ],
        tripDocs: {
          'starting': {
            'boardedStudents': ['s1'],
            'droppedOffStudents': <String>[],
          },
          'emergency': {
            'boardedStudents': ['s2'],
            'droppedOffStudents': ['s2'],
          },
        },
      );

      expect(snapshot.boardedStudents, 2);
      expect(snapshot.droppedOffStudents, 1);
      expect(snapshot.busesInEmergency, 1);
      expect(snapshot.busesOnRoad, 0);
    });
  });
}
