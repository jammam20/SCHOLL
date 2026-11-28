import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/features/audit/data/audit_log_repository.dart';
import 'package:school_admin/features/students/data/students_repository.dart';
import 'package:school_admin/features/students/presentation/bloc/students_bloc.dart';

/// The bloc under test only ever calls [updateStudent] and
/// [acceptLocationRequest] here — both captured, everything else an
/// explicit stub, so the test never touches Firestore.
class _FakeStudentsRepository implements StudentsRepository {
  Map<String, dynamic>? lastUpdate;

  @override
  Future<void> updateStudent({
    required String schoolId,
    required String studentId,
    required Map<String, dynamic> data,
  }) async {
    lastUpdate = Map<String, dynamic>.from(data);
  }

  @override
  Future<void> acceptLocationRequest({
    required String schoolId,
    required String studentId,
    required double latitude,
    required double longitude,
  }) async {}

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> watchStudents(
    String schoolId, {
    int limit = 30,
  }) => const Stream.empty();

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> watchStudentsForRoute({
    required String schoolId,
    required String routeId,
  }) => const Stream.empty();

  @override
  Future<int> countRouteStudents(String schoolId, String routeId) async => 0;

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> watchParentMembers(
    String schoolId,
  ) => const Stream.empty();

  @override
  Future<void> assignRoute({
    required String schoolId,
    required String studentId,
    required String? routeId,
  }) async {}

  @override
  Future<void> linkParent({
    required String schoolId,
    required String studentId,
    required String parentUid,
  }) async {}

  @override
  Future<void> unlinkParent({
    required String schoolId,
    required String studentId,
    required String parentUid,
  }) async {}

  @override
  Future<String> createStudent({
    required String schoolId,
    required String name,
    required String grade,
    String? parentId,
    String? phone,
  }) async => 'student-1';

  @override
  Future<void> setStudentActive({
    required String schoolId,
    required String studentId,
    required bool active,
  }) async {}

  @override
  Future<void> approveStudent({
    required String schoolId,
    required String studentId,
  }) async {}

  @override
  Future<void> deleteStudent({
    required String schoolId,
    required String studentId,
  }) async {}

  @override
  Future<void> rejectLocationRequest({
    required String schoolId,
    required String studentId,
  }) async {}
}

void main() {
  group('StudentsBloc StudentLocationChanged pickup point (note 27)', () {
    late _FakeStudentsRepository repository;
    late StudentsBloc bloc;

    setUp(() {
      repository = _FakeStudentsRepository();
      bloc = StudentsBloc(repository, auditLog: _FakeAuditLog());
      addTearDown(bloc.close);
    });

    test('should store the named pickup point with the coordinates', () async {
      bloc.add(
        StudentLocationChanged(
          schoolId: 'school-1',
          studentId: 'student-1',
          latitude: 29.99,
          longitude: 31.32,
          pickupPointId: 'point-1',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(repository.lastUpdate, isNotNull);
      expect(repository.lastUpdate!['latitude'], 29.99);
      expect(repository.lastUpdate!['longitude'], 31.32);
      expect(repository.lastUpdate!['pickupPointId'], 'point-1');
    });

    test(
      'should clear the linked point when a custom map pin is picked',
      () async {
        bloc.add(
          StudentLocationChanged(
            schoolId: 'school-1',
            studentId: 'student-1',
            latitude: 29.98,
            longitude: 31.31,
            pickupPointId: null,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(repository.lastUpdate, isNotNull);
        expect(repository.lastUpdate!.containsKey('pickupPointId'), isTrue);
        expect(repository.lastUpdate!['pickupPointId'], isNull);
      },
    );

    test('should clear the linked point when a parent-suggested location '
        'is accepted', () async {
      // This one lives in the repository, not the bloc — so the test calls
      // the real repository against a fake Firestore and reads what it
      // actually wrote. The accepted location is a custom pin, not a
      // named point, so the reference must be cleared with the coordinates.
      final firestore = _FakeFirestore();
      final repository = StudentsRepository(
        firestore: firestore,
        auditLog: _FakeAuditLog(),
      );
      await repository.acceptLocationRequest(
        schoolId: 'school-1',
        studentId: 'student-1',
        latitude: 29.98,
        longitude: 31.31,
      );
      final update = firestore.lastUpdate!;
      expect(update['latitude'], 29.98);
      expect(update['longitude'], 31.31);
      expect(update.containsKey('pickupPointId'), isTrue);
      expect(update['pickupPointId'], isNull);
      // The pending request is cleared in the same write.
      expect(update['pendingLatitude'], isNull);
    });
  });
}

// ignore: subtype_of_sealed_class
/// Captures the single document `update` the repository makes, so the
/// test reads what the real code wrote — not what a fake claims it wrote.
class _FakeDocRef extends Fake
    implements DocumentReference<Map<String, dynamic>> {
  _FakeDocRef(this.id, this.firestore);

  @override
  final String id;
  final _FakeFirestore firestore;

  @override
  Future<void> update(Map<Object, Object?> data) async {
    firestore.lastUpdate = Map<String, dynamic>.from(data);
  }

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _FakeCollection(firestore);
}

// ignore: subtype_of_sealed_class
class _FakeCollection extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  _FakeCollection(this.firestore);

  final _FakeFirestore firestore;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) =>
      _FakeDocRef(path ?? 'doc-1', firestore);
}

class _FakeFirestore extends Fake implements FirebaseFirestore {
  Map<String, dynamic>? lastUpdate;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _FakeCollection(this);
}

class _FakeAuditLog extends Fake implements AuditLogRepository {
  @override
  Future<void> recordSafely({
    required String schoolId,
    required String action,
    String actorRole = 'admin',
    String? entityType,
    String? entityId,
    String? tripId,
    String? busId,
    String? driverId,
    String? studentId,
    Map<String, dynamic> metadata = const {},
  }) async {}
}
