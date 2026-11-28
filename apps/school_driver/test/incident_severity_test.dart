import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_driver/features/audit/data/audit_log_repository.dart';
import 'package:school_driver/features/incidents/data/incidents_repository.dart';
import 'package:school_driver/features/incidents/presentation/report_incident_dialog.dart';
import 'package:school_driver/tracking/data/driver_tracking_repository.dart';
import 'package:school_shared/school_shared.dart';

class _FakeUser extends Fake implements User {
  @override
  String get uid => 'driver-1';
}

class _FakeAuth extends Fake implements FirebaseAuth {
  @override
  User? get currentUser => _FakeUser();
}

class _FakeTracking extends Fake implements DriverTrackingRepository {
  @override
  Future<({double latitude, double longitude})?> getLastKnownLocation({
    required String schoolId,
    required String tripId,
  }) async => null;
}

/// A document reference that only carries an id — the repository never
/// reads through it, it only hands it to the batch.
// ignore: subtype_of_sealed_class
class _FakeDocRef extends Fake
    implements DocumentReference<Map<String, dynamic>> {
  _FakeDocRef(this.id);

  @override
  final String id;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _FakeCollection();
}

// ignore: subtype_of_sealed_class
class _FakeCollection extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) =>
      _FakeDocRef(path ?? 'incident-1');
}

class _FakeBatch extends Fake implements WriteBatch {
  /// Every `set` the repository made, keyed by the document id it was
  /// written to — the test's only window into what was stored.
  final writes = <String, Map<String, dynamic>>{};

  @override
  void set<T>(DocumentReference<T> document, T data, [SetOptions? options]) {
    writes[document.id] = Map<String, dynamic>.from(data as Map);
  }

  @override
  Future<void> commit() async {}
}

class _FakeFirestore extends Fake implements FirebaseFirestore {
  final capturedBatch = _FakeBatch();

  @override
  WriteBatch batch() => capturedBatch;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _FakeCollection();
}

class _FakeAuditLog extends Fake implements AuditLogRepository {
  @override
  DocumentReference<Map<String, dynamic>> newEntryRef(String schoolId) =>
      _FakeDocRef('audit-1');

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
  }) => {'action': action, 'metadata': metadata};
}

void main() {
  group('IncidentsRepository.reportIncident severity (note 29)', () {
    late _FakeFirestore firestore;
    late IncidentsRepository repository;

    setUp(() {
      firestore = _FakeFirestore();
      repository = IncidentsRepository(
        firestore: firestore,
        auth: _FakeAuth(),
        tracking: _FakeTracking(),
        auditLog: _FakeAuditLog(),
      );
    });

    test('should store the severity the driver picked', () async {
      final id = await repository.reportIncident(
        schoolId: 'school-1',
        tripId: 'trip-1',
        busId: 'bus-1',
        routeId: 'route-1',
        type: IncidentType.vehicleBreakdown,
        severity: IncidentSeverity.high,
        notes: 'Brake warning light on',
      );
      final data = firestore.capturedBatch.writes[id]!;
      expect(data['severity'], 'high');
      expect(data['type'], 'vehicle_breakdown');
      // The severity travels to the audit trail too, so a high-severity
      // report is findable there without opening the incident itself.
      final audit = firestore.capturedBatch.writes['audit-1']!;
      expect((audit['metadata'] as Map)['severity'], 'high');
    });

    test('should default to medium when the caller passes none', () async {
      // The dialog always passes one (its own default is medium); this
      // covers any other caller that forgets.
      final id = await repository.reportIncident(
        schoolId: 'school-1',
        tripId: 'trip-1',
        busId: 'bus-1',
        routeId: 'route-1',
        type: IncidentType.routeBlocked,
      );
      expect(firestore.capturedBatch.writes[id]!['severity'], 'medium');
    });
  });

  group('incidentSeverityLabel (note 29)', () {
    testWidgets('should label all three severities', (tester) async {
      late BuildContext captured;
      await tester.pumpWidget(
        MaterialApp(
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Builder(
            builder: (context) {
              captured = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(incidentSeverityLabel(IncidentSeverity.low, captured), 'Low');
      expect(
        incidentSeverityLabel(IncidentSeverity.medium, captured),
        'Medium',
      );
      expect(incidentSeverityLabel(IncidentSeverity.high, captured), 'High');
    });
  });
}
