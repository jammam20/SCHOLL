import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:school_shared/school_shared.dart';

import '../domain/trip_operation_exception.dart';

class TripsRepository {
  TripsRepository({FirebaseFirestore? firestore, FirebaseAuth? auth})
    : _firestore = firestore ?? FirebaseFirestore.instance,
      _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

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

  DocumentReference<Map<String, dynamic>> _lock(String schoolId, String id) {
    return _firestore
        .collection('schools')
        .doc(schoolId)
        .collection('activeTripLocks')
        .doc(id);
  }

  // Matches the composite index (driverId ASC, scheduledAt DESC) in
  // firebase/firestore.indexes.json.
  Stream<QuerySnapshot<Map<String, dynamic>>> watchMyTrips({
    required String schoolId,
    required String driverId,
  }) {
    return _firestore
        .collection('schools')
        .doc(schoolId)
        .collection('trips')
        .where('driverId', isEqualTo: driverId)
        .orderBy('scheduledAt', descending: true)
        .snapshots();
  }

  /// One trip, live — for a page reached by pushing a specific trip (see
  /// TripDetailPage) rather than watching the whole list. Without this,
  /// a page built from a single point-in-time `SchoolTrip` snapshot never
  /// finds out about anything written to the trip afterward — most
  /// notably `routePolyline`, which functions/src/index.ts computes
  /// *after* the stop order write that opened this page in the first
  /// place, so the very first snapshot the driver ever sees is always
  /// before that field exists. The admin and parent apps don't have this
  /// bug because their own trip screens already watch a live query rather
  /// than holding a static snapshot.
  Stream<SchoolTrip?> watchTrip({
    required String schoolId,
    required String tripId,
  }) {
    return _trip(schoolId, tripId).snapshots().map((snapshot) {
      final data = snapshot.data();
      if (data == null) return null;
      return SchoolTrip.fromMap(snapshot.id, data);
    });
  }

  /// The extra timestamp fields a status update to [status] must carry so
  /// a trip's operational timestamps stay true no matter which path moved
  /// it there — not just the driver's Start tap.
  ///
  /// `startedAt` means "this trip actually went active", and the Reports
  /// tab, the control centre's on-time rate and the per-driver figures all
  /// read it. The Start tap already passes its own `startedAt`, and a trip
  /// that went active before (pause/resume, emergency resolve) already has
  /// one — so this stamps it only when the trip is becoming active, has
  /// none yet, and the caller didn't supply one. A completed trip without
  /// it used to vanish from both Reports figures (27 November, note 35:
  /// "—" after the first completed trip, filled only after the second).
  static Map<String, dynamic> timestampExtrasForActivation({
    required TripStatus status,
    required bool hasStartedAt,
    Map<String, dynamic> extra = const {},
  }) {
    if (status == TripStatus.active &&
        !hasStartedAt &&
        !extra.containsKey('startedAt')) {
      return {'startedAt': FieldValue.serverTimestamp()};
    }
    return const {};
  }

  // A transaction rather than a blind `.update()`: it re-reads the trip's
  // *current* status from the server at write time and re-validates the
  // transition against it there, inside the same atomic operation — so
  // two rapid calls (a double-tap on "Complete", a retry after a flaky
  // response) can't race past each other into an invalid state the way
  // they could if each just trusted whatever status the client had
  // cached. Still backed by firestore.rules' own isValidTripTransition as
  // the actually-authoritative check; this is what turns a rules
  // rejection into a clear, specific message instead of a raw
  // permission-denied.
  Future<void> updateStatus({
    required String schoolId,
    required String tripId,
    required TripStatus status,
    Map<String, dynamic> extra = const {},
  }) async {
    final driverId = _auth.currentUser?.uid;
    if (driverId == null) {
      throw const TripOperationException(
        TripOperationError.unauthorized,
        'You need to be signed in to do that.',
      );
    }

    final tripRef = _trip(schoolId, tripId);

    await _firestore.runTransaction((transaction) async {
      final snapshot = await transaction.get(tripRef);
      final data = snapshot.data();
      if (!snapshot.exists || data == null) {
        throw const TripOperationException(
          TripOperationError.tripNotFound,
          'This trip could not be found.',
        );
      }

      assertOwnership(
        tripDriverId: data['driverId'] as String? ?? '',
        currentUserId: driverId,
      );

      final trip = SchoolTrip.fromMap(snapshot.id, data);
      assertCanTransition(trip.status, status);

      transaction.update(tripRef, {
        'status': status.name,
        ...timestampExtrasForActivation(
          status: status,
          hasStartedAt: data['startedAt'] != null,
          extra: extra,
        ),
        ...extra,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      transaction.set(tripRef.collection('events').doc(), {
        'type': status.name,
        'driverId': driverId,
        'createdAt': FieldValue.serverTimestamp(),
      });

      // Production hardening: concurrency — a completed/cancelled trip is
      // finished business, so this is where its bus/driver lock (see the
      // admin app's TripsRepository.createTrip, which creates it) is
      // released. This is the primary release path in the whole system —
      // a driver finishing an ordinary trip, not an admin cancelling one —
      // so without it every bus/driver would stay locked out of a new
      // trip forever after their very first completed run.
      if (status == TripStatus.completed || status == TripStatus.cancelled) {
        if (trip.busId.isNotEmpty) {
          transaction.delete(_lock(schoolId, 'bus_${trip.busId}'));
        }
        if (trip.driverId.isNotEmpty) {
          transaction.delete(_lock(schoolId, 'driver_${trip.driverId}'));
        }
      }
    });
  }
}
