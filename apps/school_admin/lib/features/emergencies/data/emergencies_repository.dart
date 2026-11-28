import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:school_shared/school_shared.dart';

import '../../audit/data/audit_log_repository.dart';
import '../domain/emergency_operation_exception.dart';

/// Admin-side monitoring/resolution of emergencies raised by drivers (see
/// EmergenciesRepository in the driver app, which creates the records this
/// one only ever reads and resolves). Uses a `collectionGroup('emergencies')`
/// query — the same technique already used for the cross-school
/// `members` lookup in SuperAdminRepository — because an emergency lives
/// nested under its own trip (`schools/{schoolId}/trips/{tripId}/
/// emergencies/{emergencyId}`), and this needs every one of them across
/// every trip in the school, not just the ones on currently-live trips.
class EmergenciesRepository {
  EmergenciesRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    AuditLogRepository? auditLog,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance,
       _auditLog = auditLog ?? AuditLogRepository();

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  final AuditLogRepository _auditLog;

  DocumentReference<Map<String, dynamic>> _trip(
    String schoolId,
    String tripId,
  ) {
    return _firestore
        .collection('schools')
        .doc(schoolId)
        .collection('trips')
        .doc(tripId);
  }

  DocumentReference<Map<String, dynamic>> _emergency(
    String schoolId,
    String tripId,
    String emergencyId,
  ) {
    return _trip(schoolId, tripId).collection('emergencies').doc(emergencyId);
  }

  /// Every active emergency in the school, newest first — used for live
  /// monitoring (section 8). Pass [status] to instead pull the resolved
  /// history (section 10); omit it for the full newest-first list of both.
  Stream<QuerySnapshot<Map<String, dynamic>>> watchEmergencies({
    required String schoolId,
    EmergencyStatus? status,
    int limit = 30,
  }) {
    Query<Map<String, dynamic>> query = _firestore
        .collectionGroup('emergencies')
        .where('schoolId', isEqualTo: schoolId);
    if (status != null) {
      query = query.where('status', isEqualTo: status.value);
    }
    return query
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .snapshots();
  }

  /// Convenience over [watchEmergencies] for the live-monitoring case.
  Stream<QuerySnapshot<Map<String, dynamic>>> watchActiveEmergencies(
    String schoolId,
  ) {
    return watchEmergencies(schoolId: schoolId, status: EmergencyStatus.active);
  }

  /// Resolves any emergency in this admin's school — and, in the same
  /// transaction, returns the trip to the status it had before the
  /// emergency was raised (`statusBeforeEmergency`, recorded at raise
  /// time; see [emergencyResolutionResumeStatus] for the fallback when an
  /// older record has none). Those two writes must never land apart: a
  /// resolved record with the trip still `emergency` is the deadlock the
  /// 27 November test hit — drop-off and completion both refused, the
  /// driver told to use a "Drop off all" button the emergency status
  /// itself hides, and the only exit cancelling the trip. Authorization
  /// itself is enforced by firestore.rules (isSchoolAdmin(schoolId)) and
  /// by the app only being reachable by a signed-in school admin in the
  /// first place — there's no narrower per-record ownership to re-check
  /// client-side here (see TripsRepository.updateStatus in this same app
  /// for the same reasoning). Only the school resolves: the driver app
  /// has no resolve path at all, and the rules refuse a driver the
  /// `emergency → active/paused` move.
  Future<void> resolveEmergency({
    required String schoolId,
    required String tripId,
    required String emergencyId,
    String? resolutionNote,
  }) async {
    final adminId = _auth.currentUser?.uid;
    if (adminId == null) {
      throw const EmergencyOperationException(
        EmergencyOperationError.unauthorized,
        'You need to be signed in to do that.',
      );
    }

    final ref = _emergency(schoolId, tripId, emergencyId);
    final tripRef = _trip(schoolId, tripId);

    await _firestore.runTransaction((transaction) async {
      final snapshot = await transaction.get(ref);
      final data = snapshot.data();
      if (!snapshot.exists || data == null) {
        throw const EmergencyOperationException(
          EmergencyOperationError.emergencyNotFound,
          'This emergency could not be found.',
        );
      }

      final status =
          EmergencyStatusX.tryParse(data['status']) ?? EmergencyStatus.active;
      final eligibility = checkEmergencyResolutionEligibility(
        status: status,
        isAuthorized: true,
      );
      if (eligibility == EmergencyResolutionEligibility.alreadyResolved) {
        throw const EmergencyOperationException(
          EmergencyOperationError.emergencyAlreadyResolved,
          'This emergency has already been resolved.',
        );
      }

      // The trip must still be in `emergency` — resolving an emergency
      // whose trip already moved on (completed/cancelled by the driver
      // while this dialog was open) would otherwise write a resume status
      // onto a trip that no longer needs one.
      final tripSnapshot = await transaction.get(tripRef);
      final tripData = tripSnapshot.data();
      if (!tripSnapshot.exists || tripData == null) {
        throw const EmergencyOperationException(
          EmergencyOperationError.emergencyNotFound,
          'This trip could not be found.',
        );
      }
      final tripStatus = TripStatusX.tryParse(tripData['status']);
      if (tripStatus != TripStatus.emergency) {
        throw const EmergencyOperationException(
          EmergencyOperationError.tripNotInEmergency,
          'This trip is not in an emergency.',
        );
      }

      final resumeStatus = emergencyResolutionResumeStatus(
        data['statusBeforeEmergency'],
      );

      transaction.update(ref, {
        'status': EmergencyStatus.resolved.value,
        'resolvedAt': FieldValue.serverTimestamp(),
        'resolvedBy': adminId,
        if (resolutionNote != null && resolutionNote.trim().isNotEmpty)
          'resolutionNote': resolutionNote.trim(),
      });

      transaction.update(tripRef, {
        'status': resumeStatus.name,
        'updatedAt': FieldValue.serverTimestamp(),
      });

      transaction.set(tripRef.collection('events').doc(), {
        'type': 'emergency_resolved',
        'resolvedBy': adminId,
        'createdAt': FieldValue.serverTimestamp(),
      });
    });

    // Written after the transaction commits, never inside it: an audit
    // entry must record something that actually happened, and it must
    // never be able to roll back the resolution it describes (see
    // AuditLogRepository.recordSafely).
    await _auditLog.recordSafely(
      schoolId: schoolId,
      action: AuditActions.emergencyResolved,
      entityType: 'emergency',
      entityId: emergencyId,
      tripId: tripId,
      metadata: {'resolutionNote': ?resolutionNote?.trim()},
    );
  }
}
