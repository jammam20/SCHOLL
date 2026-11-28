import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:school_driver/features/audit/data/audit_log_repository.dart';
import 'package:school_driver/features/emergencies/data/emergencies_repository.dart';
import 'package:school_driver/features/trips/data/stop_order_repository.dart';
import 'package:school_driver/features/trips/data/trip_location_repository.dart';
import 'package:school_driver/features/trips/data/trips_repository.dart';
import 'package:school_driver/features/trips/domain/live_trip_position.dart';
import 'package:school_driver/features/trips/domain/trip_operation_exception.dart';
import 'package:school_driver/features/trips/presentation/bloc/trips_bloc.dart';
import 'package:school_driver/tracking/data/driver_tracking_repository.dart';
import 'package:school_shared/school_shared.dart';

/// A [QuerySnapshot] with just the documents the bloc actually reads —
/// [TripsBloc] only ever touches `docs` (and `size` via the snapshot
/// itself), so the rest of the interface is a cheap, honest stub.
class _FakeQuerySnapshot implements QuerySnapshot<Map<String, dynamic>> {
  _FakeQuerySnapshot(this.docs);

  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;

  @override
  List<DocumentChange<Map<String, dynamic>>> get docChanges => const [];

  @override
  SnapshotMetadata get metadata => _FakeSnapshotMetadata();

  @override
  int get size => docs.length;
}

class _FakeSnapshotMetadata implements SnapshotMetadata {
  @override
  bool get hasPendingWrites => false;

  @override
  bool get isFromCache => false;
}

// QueryDocumentSnapshot is sealed in cloud_firestore 6.9.0; this hand-
// rolled fake (project style — no mocktail in dev deps) is the only way
// to feed the bloc a snapshot without Firebase.
// ignore: subtype_of_sealed_class
class _FakeQueryDocumentSnapshot
    implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _FakeQueryDocumentSnapshot(this.id, this._data);

  @override
  final String id;

  final Map<String, dynamic> _data;

  @override
  Map<String, dynamic> data() => _data;

  @override
  bool get exists => true;

  @override
  dynamic get(Object field) => _data[field.toString()];

  @override
  dynamic operator [](Object field) => _data[field.toString()];

  @override
  SnapshotMetadata get metadata => _FakeSnapshotMetadata();

  @override
  DocumentReference<Map<String, dynamic>> get reference =>
      throw UnimplementedError('Not needed by TripsBloc');
}

Map<String, dynamic> _tripData({required String status}) {
  return {
    'schoolId': 'school-1',
    'driverId': 'driver-1',
    'routeId': 'route-1',
    'busId': 'bus-1',
    'status': status,
    'scheduledAt': DateTime(2026, 11, 27, 21, 18),
    'direction': 'outbound',
    'stopOrder': ['student-1', 'student-2'],
    'boardedStudents': <String>[],
    'droppedOffStudents': <String>[],
  };
}

class _FakeTripsRepository implements TripsRepository {
  _FakeTripsRepository(this._snapshots);

  final Stream<QuerySnapshot<Map<String, dynamic>>> _snapshots;

  int updateStatusCalls = 0;

  /// Held open by tests that need the status write to stay in flight
  /// while a duplicate tap is attempted; left null, updates complete
  /// immediately.
  Completer<void>? updateGate;

  /// Thrown by [updateStatus] instead of completing, for the failure
  /// path — proves a failed action clears its busy key rather than
  /// leaving the button spinning forever.
  Object? updateError;

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> watchMyTrips({
    required String schoolId,
    required String driverId,
  }) => _snapshots;

  @override
  Stream<SchoolTrip?> watchTrip({
    required String schoolId,
    required String tripId,
  }) => throw UnimplementedError('Not used by TripsBloc');

  @override
  Future<void> updateStatus({
    required String schoolId,
    required String tripId,
    required TripStatus status,
    Map<String, dynamic> extra = const {},
  }) async {
    updateStatusCalls++;
    final error = updateError;
    if (error != null) Error.throwWithStackTrace(error, StackTrace.current);
    final gate = updateGate;
    if (gate != null) await gate.future;
  }
}

class _FakeStopOrderRepository implements StopOrderRepository {
  /// Held open by tests that need a boarding/drop-off write to stay in
  /// flight while a duplicate tap is attempted.
  Completer<void>? writeGate;

  final List<String> boardedCalls = [];
  final List<String> droppedOffCalls = [];

  @override
  Stream<List<String>> watchStopOrder({
    required String schoolId,
    required String tripId,
  }) => throw UnimplementedError('Not used by TripsBloc');

  @override
  Stream<Set<String>> watchBoardedStudents({
    required String schoolId,
    required String tripId,
  }) => throw UnimplementedError('Not used by TripsBloc');

  @override
  Stream<Set<String>> watchDroppedOffStudents({
    required String schoolId,
    required String tripId,
  }) => throw UnimplementedError('Not used by TripsBloc');

  @override
  Future<void> computeInitialOrder({
    required String schoolId,
    required String tripId,
    required String routeId,
    TripDirection direction = TripDirection.outbound,
  }) async {}

  @override
  Future<void> setStopOrder({
    required String schoolId,
    required String tripId,
    required List<String> order,
  }) async {}

  @override
  Future<void> markBoarded({
    required String schoolId,
    required String tripId,
    required String studentId,
  }) async {
    boardedCalls.add(studentId);
    final gate = writeGate;
    if (gate != null) await gate.future;
  }

  @override
  Future<void> markDroppedOff({
    required String schoolId,
    required String tripId,
    required String studentId,
  }) async {
    droppedOffCalls.add(studentId);
    final gate = writeGate;
    if (gate != null) await gate.future;
  }
}

class _FakeTripLocationRepository implements TripLocationRepository {
  @override
  Stream<LiveTripPosition?> watchTripPosition({
    required String schoolId,
    required String tripId,
  }) => Stream<LiveTripPosition?>.value(null);
}

class _FakeEmergenciesRepository implements EmergenciesRepository {
  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> watchActiveEmergency({
    required String schoolId,
    required String tripId,
  }) => const Stream.empty();

  @override
  Future<String> createEmergency({
    required String schoolId,
    required String tripId,
    required EmergencyType type,
    String? driverNote,
  }) async => 'emergency-1';
}

class _FakeAuditLogRepository implements AuditLogRepository {
  @override
  DocumentReference<Map<String, dynamic>> newEntryRef(String schoolId) =>
      throw UnimplementedError('Not used by TripsBloc');

  @override
  Map<String, dynamic> buildEntry({
    required String schoolId,
    required String action,
    String? entityType,
    String? entityId,
    String? tripId,
    String? busId,
    String? studentId,
    Map<String, dynamic> metadata = const {},
  }) => {};

  @override
  Future<void> record({
    required String schoolId,
    required String action,
    String? entityType,
    String? entityId,
    String? tripId,
    String? busId,
    String? studentId,
    Map<String, dynamic> metadata = const {},
  }) async {}

  @override
  Future<void> recordSafely({
    required String schoolId,
    required String action,
    String? entityType,
    String? entityId,
    String? tripId,
    String? busId,
    String? studentId,
    Map<String, dynamic> metadata = const {},
  }) async {}
}

/// Builds a [TripsBloc] wired entirely to fakes — no Firebase SDK class
/// is ever constructed, so these tests exercise the bloc's own in-flight
/// tracking and duplicate-drop logic rather than Firestore itself.
class _Harness {
  _Harness() {
    trips = _FakeTripsRepository(tripsController.stream);
    stopOrder = _FakeStopOrderRepository();
    tracking = DriverTrackingRepository(
      isLocationServiceEnabled: () async => true,
      checkPermission: () async {
        // Held open by the Resume test so the permission prompt window —
        // the longest silent stretch of any driver action — stays in
        // flight while a duplicate Resume is attempted.
        final gate = permissionGate;
        if (gate != null) await gate.future;
        return LocationPermission.whileInUse;
      },
      currentDriverId: () => 'driver-1',
      positionStream: (_) => positionController.stream,
      currentPosition: () async => null,
      writeLocation: (_, _, _) async {},
    );
    bloc = TripsBloc(
      trips,
      tracking,
      stopOrder,
      _FakeEmergenciesRepository(),
      _FakeAuditLogRepository(),
      _FakeTripLocationRepository(),
    );
  }

  final tripsController =
      StreamController<QuerySnapshot<Map<String, dynamic>>>();
  // Broadcast on purpose: on a paused trip tracking never starts, so
  // nothing ever listens to this stream — and a single-subscription
  // controller's close() future only completes once its close event is
  // delivered to a listener, which would hang tearDown forever.
  final positionController = StreamController<Position>.broadcast();

  late final _FakeTripsRepository trips;
  late final _FakeStopOrderRepository stopOrder;
  late final DriverTrackingRepository tracking;
  late final TripsBloc bloc;

  Completer<void>? permissionGate;

  /// Drives the bloc to [TripsLoaded] with one trip in [status].
  Future<TripsLoaded> startWithTrip({required String status}) async {
    final loaded = bloc.stream.firstWhere((state) => state is TripsLoaded);
    bloc.add(TripsStarted(schoolId: 'school-1', driverId: 'driver-1'));
    tripsController.add(
      _FakeQuerySnapshot([
        _FakeQueryDocumentSnapshot('trip-1', _tripData(status: status)),
      ]),
    );
    return (await loaded) as TripsLoaded;
  }

  Future<void> dispose() async {
    await bloc.close();
    await tripsController.close();
    await positionController.close();
  }
}

/// Lets a just-added event's handler run its synchronous prefix (the
/// duplicate check in [_runAction] lives there) without waiting for any
/// real work to finish.
Future<void> _flushEventLoop() async {
  for (var i = 0; i < 3; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<TripsLoaded> _waitForBusy(TripsBloc bloc, String key) {
  return bloc.stream
      .firstWhere(
        (state) => state is TripsLoaded && state.busyActions.contains(key),
      )
      .then((state) => state as TripsLoaded);
}

Future<TripsLoaded> _waitForIdle(TripsBloc bloc) {
  return bloc.stream
      .firstWhere((state) => state is TripsLoaded && state.busyActions.isEmpty)
      .then((state) => state as TripsLoaded);
}

void main() {
  group('TripsBloc busy actions (notes 3/4)', () {
    late _Harness harness;

    setUp(() {
      harness = _Harness();
    });

    tearDown(() => harness.dispose());

    test('should mark Pause busy and run its write exactly once', () async {
      await harness.startWithTrip(status: 'active');
      harness.trips.updateGate = Completer<void>();

      final busy = _waitForBusy(harness.bloc, TripActionKeys.pause);
      harness.bloc.add(
        TripPauseRequested(schoolId: 'school-1', tripId: 'trip-1'),
      );
      final busyState = await busy;
      expect(busyState.busyActions, {TripActionKeys.pause});
      expect(harness.trips.updateStatusCalls, 1);

      final idle = _waitForIdle(harness.bloc);
      harness.trips.updateGate!.complete();
      expect((await idle).busyActions, isEmpty);
    });

    test(
      'should drop a second Pause while the first is still in flight',
      () async {
        await harness.startWithTrip(status: 'active');
        harness.trips.updateGate = Completer<void>();

        final busy = _waitForBusy(harness.bloc, TripActionKeys.pause);
        harness.bloc.add(
          TripPauseRequested(schoolId: 'school-1', tripId: 'trip-1'),
        );
        await busy;

        harness.bloc.add(
          TripPauseRequested(schoolId: 'school-1', tripId: 'trip-1'),
        );
        await _flushEventLoop();
        expect(harness.trips.updateStatusCalls, 1);

        final idle = _waitForIdle(harness.bloc);
        harness.trips.updateGate!.complete();
        final idleState = await idle;
        expect(idleState.busyActions, isEmpty);
        expect(idleState.actionError, isNull);
        expect(harness.trips.updateStatusCalls, 1);
      },
    );

    test('should keep Resume busy while the permission check is in flight '
        'and drop a duplicate Resume', () async {
      await harness.startWithTrip(status: 'paused');
      harness.permissionGate = Completer<void>();

      final busy = _waitForBusy(harness.bloc, TripActionKeys.resume);
      harness.bloc.add(
        TripResumeRequested(schoolId: 'school-1', tripId: 'trip-1'),
      );
      await busy;
      // The status write has not even started — the action is still
      // waiting on the permission prompt, the exact window in which
      // the 27 Nov test saw Resume "do nothing" three times.
      expect(harness.trips.updateStatusCalls, 0);

      harness.bloc.add(
        TripResumeRequested(schoolId: 'school-1', tripId: 'trip-1'),
      );
      await _flushEventLoop();
      expect(harness.trips.updateStatusCalls, 0);

      final idle = _waitForIdle(harness.bloc);
      harness.permissionGate!.complete();
      final idleState = await idle;
      expect(idleState.busyActions, isEmpty);
      expect(idleState.actionError, isNull);
      expect(harness.trips.updateStatusCalls, 1);
    });

    test('should clear the busy key and surface the error when the write '
        'fails', () async {
      await harness.startWithTrip(status: 'paused');
      harness.trips.updateError = const TripOperationException(
        TripOperationError.tripNotActive,
        'This trip is no longer active.',
      );

      final failed = harness.bloc.stream.firstWhere(
        (state) => state is TripsLoaded && state.actionError != null,
      );
      harness.bloc.add(
        TripCancelRequested(schoolId: 'school-1', tripId: 'trip-1'),
      );
      final failedState = (await failed) as TripsLoaded;
      expect(failedState.busyActions, isEmpty);
      expect(failedState.actionError, 'This trip is no longer active.');
      expect(harness.trips.updateStatusCalls, 1);
    });

    test(
      'should run Board for one student once despite a double tap',
      () async {
        await harness.startWithTrip(status: 'active');
        harness.stopOrder.writeGate = Completer<void>();

        final busy = _waitForBusy(
          harness.bloc,
          TripActionKeys.board('student-1'),
        );
        harness.bloc.add(
          TripStudentBoarded(
            schoolId: 'school-1',
            tripId: 'trip-1',
            studentId: 'student-1',
          ),
        );
        final busyState = await busy;
        expect(busyState.busyActions, {TripActionKeys.board('student-1')});
        expect(harness.stopOrder.boardedCalls, ['student-1']);

        harness.bloc.add(
          TripStudentBoarded(
            schoolId: 'school-1',
            tripId: 'trip-1',
            studentId: 'student-1',
          ),
        );
        await _flushEventLoop();
        expect(harness.stopOrder.boardedCalls, ['student-1']);

        final idle = _waitForIdle(harness.bloc);
        harness.stopOrder.writeGate!.complete();
        expect((await idle).busyActions, isEmpty);
        expect(harness.stopOrder.boardedCalls, ['student-1']);
      },
    );

    test('should let Board for a second student run while the first is '
        'still in flight', () async {
      await harness.startWithTrip(status: 'active');
      harness.stopOrder.writeGate = Completer<void>();

      final firstBusy = _waitForBusy(
        harness.bloc,
        TripActionKeys.board('student-1'),
      );
      harness.bloc.add(
        TripStudentBoarded(
          schoolId: 'school-1',
          tripId: 'trip-1',
          studentId: 'student-1',
        ),
      );
      await firstBusy;

      final secondBusy = _waitForBusy(
        harness.bloc,
        TripActionKeys.board('student-2'),
      );
      harness.bloc.add(
        TripStudentBoarded(
          schoolId: 'school-1',
          tripId: 'trip-1',
          studentId: 'student-2',
        ),
      );
      final bothBusy = await secondBusy;
      expect(bothBusy.busyActions, {
        TripActionKeys.board('student-1'),
        TripActionKeys.board('student-2'),
      });
      expect(harness.stopOrder.boardedCalls, ['student-1', 'student-2']);

      final idle = _waitForIdle(harness.bloc);
      harness.stopOrder.writeGate!.complete();
      expect((await idle).busyActions, isEmpty);
    });

    test(
      'should run Drop off for one student once despite a double tap',
      () async {
        await harness.startWithTrip(status: 'active');
        harness.stopOrder.writeGate = Completer<void>();

        final busy = _waitForBusy(
          harness.bloc,
          TripActionKeys.dropOff('student-1'),
        );
        harness.bloc.add(
          TripStudentDroppedOff(
            schoolId: 'school-1',
            tripId: 'trip-1',
            studentId: 'student-1',
          ),
        );
        await busy;
        expect(harness.stopOrder.droppedOffCalls, ['student-1']);

        harness.bloc.add(
          TripStudentDroppedOff(
            schoolId: 'school-1',
            tripId: 'trip-1',
            studentId: 'student-1',
          ),
        );
        await _flushEventLoop();
        expect(harness.stopOrder.droppedOffCalls, ['student-1']);

        final idle = _waitForIdle(harness.bloc);
        harness.stopOrder.writeGate!.complete();
        expect((await idle).busyActions, isEmpty);
        expect(harness.stopOrder.droppedOffCalls, ['student-1']);
      },
    );

    test('should run Drop off all once despite a double tap', () async {
      await harness.startWithTrip(status: 'active');
      harness.stopOrder.writeGate = Completer<void>();

      final busy = _waitForBusy(harness.bloc, TripActionKeys.dropOffAll);
      harness.bloc.add(
        TripStudentsDroppedOff(
          schoolId: 'school-1',
          tripId: 'trip-1',
          studentIds: ['student-1', 'student-2'],
        ),
      );
      final busyState = await busy;
      expect(busyState.busyActions, {TripActionKeys.dropOffAll});
      // The batch drops students one at a time and the write gate is
      // still held, so only the first student has been recorded yet —
      // the second lands once the gate opens below.
      expect(harness.stopOrder.droppedOffCalls, ['student-1']);

      harness.bloc.add(
        TripStudentsDroppedOff(
          schoolId: 'school-1',
          tripId: 'trip-1',
          studentIds: ['student-1', 'student-2'],
        ),
      );
      await _flushEventLoop();
      expect(harness.stopOrder.droppedOffCalls, ['student-1']);

      final idle = _waitForIdle(harness.bloc);
      harness.stopOrder.writeGate!.complete();
      expect((await idle).busyActions, isEmpty);
      expect(harness.stopOrder.droppedOffCalls, ['student-1', 'student-2']);
    });
  });
}
