import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/features/trips/data/trips_repository.dart';
import 'package:school_admin/features/trips/presentation/bloc/trips_bloc.dart';
import 'package:school_shared/school_shared.dart';

/// The bloc under test only ever calls [createTrip] (and, for the
/// failure case, throws from it) — everything else is an explicit stub,
/// so the test never touches Firestore.
class _FakeTripsRepository implements TripsRepository {
  int createCalls = 0;
  Exception? createError;

  @override
  Future<String> createTrip({
    required String schoolId,
    required String routeId,
    required String routeName,
    required String busId,
    required String busName,
    required String busPlateNumber,
    required String driverId,
    required String driverName,
    required DateTime scheduledAt,
    TripDirection direction = TripDirection.outbound,
  }) async {
    createCalls++;
    if (createError != null) throw createError!;
    return 'trip-1';
  }

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> watchTrips(
    String schoolId, {
    int limit = 30,
  }) => const Stream.empty();

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> watchTrip({
    required String schoolId,
    required String tripId,
  }) => const Stream.empty();

  @override
  Future<void> updateStatus({
    required String schoolId,
    required String tripId,
    required String status,
  }) async {}

  @override
  Future<void> reassignTrip({
    required String schoolId,
    required String tripId,
    String? busId,
    String? busName,
    String? busPlateNumber,
    String? driverId,
    String? driverName,
    String? reason,
  }) async {}

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> watchReassignments({
    required String schoolId,
    required String tripId,
  }) => const Stream.empty();
}

TripCreated _createEvent() => TripCreated(
  schoolId: 'school-1',
  routeId: 'route-1',
  routeName: 'Route 1',
  busId: 'bus-1',
  busName: 'Bus 1',
  busPlateNumber: 'ABC-123',
  driverId: 'driver-1',
  driverName: 'Driver One',
  scheduledAt: DateTime(2026, 11, 29, 7, 30),
);

void main() {
  group('TripsBloc TripCreated (note 33)', () {
    test('should confirm the save immediately, without waiting for the '
        'live list snapshot to arrive', () async {
      final repository = _FakeTripsRepository();
      final bloc = TripsBloc(repository);
      addTearDown(bloc.close);

      bloc.add(_createEvent());
      await expectLater(
        bloc.stream,
        emits(
          isA<TripsActionSucceeded>().having(
            (state) => state.kind,
            'kind',
            TripActionKind.created,
          ),
        ),
      );
      expect(repository.createCalls, 1);
    });

    test(
      'should still report a failed create without blanking the list',
      () async {
        final repository = _FakeTripsRepository()
          ..createError = Exception('conflict');
        final bloc = TripsBloc(repository);
        addTearDown(bloc.close);

        bloc.add(_createEvent());
        await expectLater(bloc.stream, emits(isA<TripsActionFailure>()));
      },
    );
  });
}
