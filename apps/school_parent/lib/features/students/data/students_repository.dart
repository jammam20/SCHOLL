import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:school_shared/school_shared.dart';

import '../../../app/analytics.dart';
import 'audit_log_repository.dart';

class StudentsRepository {
  StudentsRepository({
    FirebaseFirestore? firestore,
    AuditLogRepository? auditLog,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _auditLog = auditLog ?? AuditLogRepository();

  final FirebaseFirestore _firestore;
  final AuditLogRepository _auditLog;

  CollectionReference<Map<String, dynamic>> _students(String schoolId) {
    return _firestore
        .collection('schools')
        .doc(schoolId)
        .collection('students');
  }

  /// Today's attendance record for one child, or null when nothing has
  /// been recorded yet.
  ///
  /// A parent may read this for their own child (firestore.rules'
  /// `attendanceRecords` read rule checks `parentIds`), which is what
  /// makes a driver's no-show report visible on the parent's side at all:
  /// the driver is not allowed to write `students/{id}.absentOn`, so the
  /// attendance record is the only place that fact lands where a parent
  /// can see it.
  Stream<AttendanceRecord?> watchTodayAttendance({
    required String schoolId,
    required String studentId,
  }) {
    return _firestore
        .collection('schools')
        .doc(schoolId)
        .collection('attendanceRecords')
        .doc(AttendanceRecord.idFor(studentId: studentId, date: todayIsoDate()))
        .snapshots()
        .map((snapshot) {
          final data = snapshot.data();
          if (!snapshot.exists || data == null) return null;
          return AttendanceRecord.fromMap(data);
        })
        // A parent whose child has no record for today gets a normal empty
        // result, not an error surfaced on the home screen.
        .handleError((Object _) => null);
  }

  /// Adds a child directly from the parent app — always pending admin
  /// approval (firestore.rules enforces `approved: false` and that the
  /// caller is the sole listed parent; a route/pickup point can't be set
  /// here either, only once the school approves the student and assigns
  /// them — see the `students/{studentId}` create rule).
  Future<String> addChild({
    required String schoolId,
    required String parentUid,
    required String name,
  }) async {
    final ref = _students(schoolId).doc();
    await ref.set({
      'id': ref.id,
      'schoolId': schoolId,
      'name': name.trim(),
      'isActive': true,
      'approved': false,
      'parentIds': [parentUid],
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    AppAnalytics.logChildAdded();
    return ref.id;
  }

  /// Marks (or clears) a student absent for one day — see
  /// Student.absentOn/isAbsentToday. Restricted by firestore.rules to just
  /// this field, for a parent linked to the student. `absentOn` only ever
  /// holds *today's* value (it's overwritten on the next change), so
  /// marking someone absent also appends a standalone log entry — the
  /// only durable record of attendance history the admin's reports can
  /// read.
  Future<void> setAbsent({
    required String schoolId,
    required String studentId,
    required String studentName,
    required String? absentOn,
  }) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final batch = _firestore.batch();
    batch.update(_students(schoolId).doc(studentId), {
      'absentOn': absentOn,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    if (absentOn != null && uid != null) {
      batch.set(_absenceLog(schoolId).doc(), {
        'studentId': studentId,
        'studentName': studentName,
        'date': absentOn,
        'recordedBy': uid,
        'createdAt': FieldValue.serverTimestamp(),
      });
    }
    // Feature: absence data integrity — upserts the canonical one-per-
    // (student, day) record (merged into the SAME doc id every time, see
    // AttendanceRecord.idFor) instead of only appending to absenceLog
    // above, so a parent toggling absent -> present -> absent for the same
    // day settles on one final state for reporting instead of being
    // counted as two absences. `absentOn` is always about *today* (see
    // Student.absentOn's own doc comment), so clearing it (null) means
    // "not absent today" just as surely as setting it means "absent on
    // absentOn".
    if (uid != null) {
      final date = absentOn ?? todayIsoDate();
      batch.set(
        _attendanceRecords(schoolId)
            .doc(AttendanceRecord.idFor(studentId: studentId, date: date)),
        AttendanceRecord(
          source: AttendanceSource.parent,
          studentId: studentId,
          schoolId: schoolId,
          date: date,
          isAbsent: absentOn != null,
          updatedBy: uid,
          studentName: studentName,
        ).toMap(),
        SetOptions(merge: true),
      );
    }
    return batch.commit();
  }

  /// Replaces the whole `authorizedPickupPersons` list on a student —
  /// the people a parent has authorized to collect their own child
  /// (Feature: Secure Student Pickup).
  ///
  /// What this actually does, and nothing more: it records the parent's
  /// authorization on the student's own record so a driver can see the
  /// name they're expecting. It grants the named person no account, no
  /// login, and no access to this system, and it performs no identity
  /// check of its own — the only check that happens is whatever the driver
  /// does at the door against this list.
  ///
  /// Written as a whole-list replacement rather than an
  /// arrayUnion/arrayRemove because firestore.rules allow-lists the
  /// *fields* an update may touch, not the operations — and a full
  /// replacement is what makes "remove this person" expressible at all.
  /// Restricted by that rule to a parent of an already-approved student,
  /// and to this field plus `updatedAt`.
  Future<void> setAuthorizedPickupPersons({
    required String schoolId,
    required String studentId,
    required List<AuthorizedPickupPerson> persons,
  }) async {
    await _students(schoolId).doc(studentId).update({
      'authorizedPickupPersons': persons.map((p) => p.toMap()).toList(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    // Production hardening: who may collect a child is security-sensitive
    // (Feature: Secure Student Pickup) — a durable record of *who set the
    // list to what* matters for exactly the same reason a pickup
    // verification attempt itself is recorded.
    await _auditLog.recordSafely(
      schoolId: schoolId,
      action: AuditActions.authorizedPickupPersonsUpdated,
      entityType: 'student',
      entityId: studentId,
      studentId: studentId,
      metadata: {'count': persons.length},
    );
  }

  /// Replaces the whole `scheduledAbsenceDates` list on a student — future
  /// dates a parent has scheduled ahead of time (Feature: Student
  /// Ridership). Same whole-list-replacement shape as
  /// [setAuthorizedPickupPersons], for the same reason: firestore.rules
  /// allow-lists the field, not the operation, so a full replacement is
  /// what makes removing a date expressible at all.
  ///
  /// Prunes any date strictly before today before writing — a scheduled
  /// absence that's already in the past is just clutter for the parent to
  /// scroll past, and Student.isAbsentOn only ever checks a specific date
  /// anyway, so keeping past dates around serves no purpose.
  Future<void> setScheduledAbsences({
    required String schoolId,
    required String studentId,
    required List<String> dates,
  }) {
    final today = todayIsoDate();
    final pruned =
        dates.where((date) => date.compareTo(today) >= 0).toSet().toList()
          ..sort();
    return _students(schoolId).doc(studentId).update({
      'scheduledAbsenceDates': pruned,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Sets the safety radius the bus has to be inside before a driver can
  /// record this child as picked up or handed over (Feature: boarding
  /// safety radius).
  ///
  /// This is the parent's call, not the school's: it is their doorstep, and
  /// only they know whether the bus stopping at the corner still counts as
  /// "at our place". Clamped to [minPickupRadiusMetres]..
  /// [maxPickupRadiusMetres] here as well as in the UI — a radius of a few
  /// metres would make a legitimate pickup impossible to record through
  /// ordinary GPS error, and one of several kilometres would mean nothing
  /// at all.
  Future<void> setPickupRadius({
    required String schoolId,
    required String studentId,
    required double metres,
  }) {
    final clamped = metres.clamp(minPickupRadiusMetres, maxPickupRadiusMetres);
    return _students(schoolId).doc(studentId).update({
      'pickupRadiusMetres': clamped,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Proposes a new pickup/drop-off location for an already-approved child
  /// (Feature: Parent can add child location). This never touches the
  /// official `latitude`/`longitude` fields — firestore.rules restricts a
  /// parent to exactly `pendingLatitude`/`pendingLongitude`/
  /// `pendingLocationRequestedAt` — so the change only becomes official
  /// once a school admin reviews and accepts it (see the admin app's
  /// StudentsRepository.acceptLocationRequest).
  Future<void> proposeLocationChange({
    required String schoolId,
    required String studentId,
    required double latitude,
    required double longitude,
  }) async {
    await _students(schoolId).doc(studentId).update({
      'pendingLatitude': latitude,
      'pendingLongitude': longitude,
      'pendingLocationRequestedAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    // Feature: activity timeline — the admin's per-student detail view
    // reads this same auditLog collection, so a parent's own submission
    // shows up right alongside the accept/reject it led to.
    await _auditLog.recordSafely(
      schoolId: schoolId,
      action: AuditActions.studentLocationRequestSubmitted,
      entityType: 'student',
      entityId: studentId,
      studentId: studentId,
      metadata: {'latitude': latitude, 'longitude': longitude},
    );
  }

  /// A collision-free id for a newly added [AuthorizedPickupPerson].
  /// Firestore's own client-side id generator, taken from a document
  /// reference that is never written — cheaper and safer than hashing a
  /// timestamp, and identical to how [addChild] gets its student id.
  String newPickupPersonId(String schoolId) => _students(schoolId).doc().id;

  CollectionReference<Map<String, dynamic>> _absenceLog(String schoolId) {
    return _firestore
        .collection('schools')
        .doc(schoolId)
        .collection('absenceLog');
  }

  CollectionReference<Map<String, dynamic>> _attendanceRecords(
    String schoolId,
  ) {
    return _firestore
        .collection('schools')
        .doc(schoolId)
        .collection('attendanceRecords');
  }
}
