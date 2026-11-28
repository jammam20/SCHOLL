import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:geolocator/geolocator.dart';
import 'package:school_shared/school_shared.dart';

import '../../../../app/analytics.dart';
import '../../../../tracking/data/driver_tracking_repository.dart';
import '../../../../tracking/domain/driver_tracking_status.dart';
import '../../../audit/data/audit_log_repository.dart';
import '../../../emergencies/data/emergencies_repository.dart';
import '../../data/stop_order_repository.dart';
import '../../data/trip_location_repository.dart';
import '../../data/trips_repository.dart';
import '../../domain/live_trip_position.dart';
import '../../domain/trip_operation_exception.dart';

/// Identifies one in-flight driver action in [TripsLoaded.busyActions]
/// (notes 3/4): a tap that starts Firestore work with no visible
/// acknowledgement is what made Pause/Resume/Board/Drop look "missed" in
/// the 27 Nov test, so the bloc tracks exactly which action is running and
/// the UI spins that button — and a second tap on the same action while it
/// is still running is dropped instead of running the same transaction
/// twice. Board/drop-off keys carry the student id, so boarding one
/// student never blocks boarding the next.
abstract final class TripActionKeys {
  static const pause = 'pause';
  static const resume = 'resume';
  static const complete = 'complete';
  static const start = 'start';
  static const cancel = 'cancel';
  static const emergency = 'emergency';
  static const dropOffAll = 'dropOffAll';
  static String board(String studentId) => 'board:$studentId';
  static String dropOff(String studentId) => 'dropOff:$studentId';
}

abstract class TripsEvent {}

class TripsStarted extends TripsEvent {
  TripsStarted({required this.schoolId, required this.driverId});
  final String schoolId;
  final String driverId;
}

/// scheduled -> starting -> (location tracking starts) -> active
class TripStartRequested extends TripsEvent {
  TripStartRequested({
    required this.schoolId,
    required this.tripId,
    required this.routeId,
    required this.alreadyStarting,
  });
  final String schoolId;
  final String tripId;
  // Needed to look up which students are on this trip's route, so an
  // initial nearest-neighbor pickup order can be computed when it starts.
  final String routeId;
  // True when the trip is already in the transient 'starting' status (e.g.
  // a previous attempt updated the status but failed to start tracking) —
  // skip re-requesting that transition and go straight to tracking + active.
  final bool alreadyStarting;
}

class TripStopOrderChanged extends TripsEvent {
  TripStopOrderChanged({
    required this.schoolId,
    required this.tripId,
    required this.order,
  });
  final String schoolId;
  final String tripId;
  final List<String> order;
}

/// A manual retry for the initial pickup-order computation — surfaced as a
/// "Retry" action on the driver's "Computing today's pickup order…" empty
/// state. [TripStartRequested] already fires this once, best-effort,
/// without blocking the trip from starting; this exists so a trip whose
/// first attempt genuinely never resolved (a GPS fetch that failed or
/// never returned) isn't stuck on that empty state forever with no way
/// forward.
class TripStopOrderRecomputeRequested extends TripsEvent {
  TripStopOrderRecomputeRequested({
    required this.schoolId,
    required this.tripId,
    required this.routeId,
    required this.direction,
  });
  final String schoolId;
  final String tripId;
  final String routeId;
  final TripDirection direction;
}

class TripStudentBoarded extends TripsEvent {
  TripStudentBoarded({
    required this.schoolId,
    required this.tripId,
    required this.studentId,
  });
  final String schoolId;
  final String tripId;
  final String studentId;
}

class TripStudentDroppedOff extends TripsEvent {
  TripStudentDroppedOff({
    required this.schoolId,
    required this.tripId,
    required this.studentId,
  });
  final String schoolId;
  final String tripId;
  final String studentId;
}

/// "Drop off all" as a single event rather than one event per student.
///
/// Each drop-off is a Firestore transaction on the *same* trip document, so
/// dispatching one event per student let them all run concurrently (bloc's
/// default transformer) and contend for that document. Observed on a real
/// run: seven students confirmed, six recorded, one silently left on board.
/// Handled one at a time, each transaction sees the previous one's commit.
class TripStudentsDroppedOff extends TripsEvent {
  TripStudentsDroppedOff({
    required this.schoolId,
    required this.tripId,
    required this.studentIds,
  });
  final String schoolId;
  final String tripId;
  final List<String> studentIds;
}

class TripPauseRequested extends TripsEvent {
  TripPauseRequested({required this.schoolId, required this.tripId});
  final String schoolId;
  final String tripId;
}

class TripResumeRequested extends TripsEvent {
  TripResumeRequested({required this.schoolId, required this.tripId});
  final String schoolId;
  final String tripId;
}

class TripCompleteRequested extends TripsEvent {
  TripCompleteRequested({required this.schoolId, required this.tripId});
  final String schoolId;
  final String tripId;
}

class TripEmergencyRequested extends TripsEvent {
  TripEmergencyRequested({
    required this.schoolId,
    required this.tripId,
    required this.emergencyType,
    this.driverNote,
  });
  final String schoolId;
  final String tripId;
  final EmergencyType emergencyType;
  final String? driverNote;
}

class TripCancelRequested extends TripsEvent {
  TripCancelRequested({
    required this.schoolId,
    required this.tripId,
    this.reason,
  });
  final String schoolId;
  final String tripId;
  // Optional — no UI currently collects this, but the trip document and
  // event log both support it (see SchoolTrip.cancelReason) for whenever
  // a later phase adds a "why are you cancelling" prompt.
  final String? reason;
}

class _TripsSnapshotReceived extends TripsEvent {
  _TripsSnapshotReceived(this.snapshot);
  final QuerySnapshot<Map<String, dynamic>> snapshot;
}

class _TripsSnapshotFailed extends TripsEvent {
  _TripsSnapshotFailed(this.message);
  final String message;
}

/// Production hardening: GPS failure handling — forwards
/// DriverTrackingRepository.statusStream into the bloc so the UI can react
/// to it through the same BlocListener pattern it already uses for
/// `actionError`, rather than the driver app needing a second, parallel
/// state-management mechanism just for tracking health.
class _TrackingStatusChanged extends TripsEvent {
  _TrackingStatusChanged(this.status);
  final DriverTrackingStatus status;
}

/// A live position arrived on the tracked trip's RTDB node — the same node
/// the driver's own tracking writes to. It is the one fact that proves a
/// recorded permission failure stale (note 34): the trip is being tracked
/// now, whatever the last status said.
class _LivePositionReceived extends TripsEvent {}

abstract class TripsState {
  const TripsState();
}

class TripsInitial extends TripsState {}

class TripsLoading extends TripsState {}

class TripsLoaded extends TripsState {
  TripsLoaded(
    this.snapshot, {
    this.actionError,
    this.actionErrorCode,
    this.trackingStatus = DriverTrackingStatus.stopped,
    this.hasLivePosition = false,
    this.busyActions = const {},
  });
  final QuerySnapshot<Map<String, dynamic>> snapshot;
  final String? actionError;
  // Production hardening: carried alongside the plain-English [actionError]
  // so the presentation layer can localize specific, newly-added error
  // codes (bus capacity, in Arabic) without having to retrofit l10n onto
  // every pre-existing TripOperationException message in this app — see
  // driver_tracking_banner.dart's sibling handling of tracking status for
  // the same pattern.
  final TripOperationError? actionErrorCode;
  final DriverTrackingStatus trackingStatus;
  // True once a live position has actually arrived on the tracked trip's
  // RTDB node in this session (see [_LivePositionReceived]). The
  // permission signal hides on this fact, not on the trip becoming active
  // — a trip can be active while its driver app still has no permission
  // at all, and a permission failure recorded before the first fix is
  // stale the moment the fix lands.
  final bool hasLivePosition;
  // Keys of the driver actions currently in flight (see [TripActionKeys])
  // — one entry per action, so the UI can spin the exact button that was
  // tapped and ignore a second tap on it until the first finishes. The
  // set instance is replaced, never mutated, whenever keys change, so a
  // `BlocSelector`/`context.select` on it only rebuilds when the busy set
  // actually changes.
  final Set<String> busyActions;
}

class TripsFailure extends TripsState {
  TripsFailure(this.message);
  final String message;
}

class TripsBloc extends Bloc<TripsEvent, TripsState> {
  TripsBloc(
    this._repository,
    this._tracking, [
    StopOrderRepository? stopOrder,
    EmergenciesRepository? emergencies,
    AuditLogRepository? auditLog,
    TripLocationRepository? locations,
  ]) : _stopOrder = stopOrder ?? StopOrderRepository(),
       _emergencies = emergencies ?? EmergenciesRepository(tracking: _tracking),
       _auditLog = auditLog ?? AuditLogRepository(),
       _locations = locations ?? TripLocationRepository(),
       super(TripsInitial()) {
    on<TripsStarted>(_onStarted);
    on<_TripsSnapshotReceived>(_onSnapshot);
    on<_TripsSnapshotFailed>(_onFailure);
    on<_TrackingStatusChanged>(_onTrackingStatusChanged);
    on<_LivePositionReceived>(_onLivePositionReceived);
    on<TripStartRequested>(_onStartRequested);
    on<TripStopOrderChanged>(_onStopOrderChanged);
    on<TripStopOrderRecomputeRequested>(_onStopOrderRecomputeRequested);
    on<TripStudentBoarded>(_onStudentBoarded);
    on<TripStudentDroppedOff>(_onStudentDroppedOff);
    on<TripStudentsDroppedOff>(_onStudentsDroppedOff);
    on<TripPauseRequested>(_onPauseRequested);
    on<TripResumeRequested>(_onResumeRequested);
    on<TripCompleteRequested>(_onCompleteRequested);
    on<TripEmergencyRequested>(_onEmergencyRequested);
    on<TripCancelRequested>(_onCancelRequested);
    _trackingStatusSubscription = _tracking.statusStream.listen(
      (status) => add(_TrackingStatusChanged(status)),
    );
  }

  final TripsRepository _repository;
  final DriverTrackingRepository _tracking;
  final StopOrderRepository _stopOrder;
  final EmergenciesRepository _emergencies;
  final AuditLogRepository _auditLog;
  final TripLocationRepository _locations;

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _subscription;
  StreamSubscription<DriverTrackingStatus>? _trackingStatusSubscription;
  StreamSubscription<LiveTripPosition?>? _livePositionSubscription;

  /// Carried forward into every freshly-emitted [TripsLoaded] (from
  /// [_onSnapshot] and every [_runAction] outcome) so a boarding action or a
  /// new Firestore snapshot never resets the tracking banner back to
  /// "stopped" — tracking health and the trip list are two independent
  /// facts folded into one state object for the UI's convenience.
  DriverTrackingStatus _lastTrackingStatus = DriverTrackingStatus.stopped;

  /// Whether a live position has arrived on the tracked trip's RTDB node
  /// in this session — carried into every [TripsLoaded] alongside
  /// [_lastTrackingStatus] for the same reason. Set by
  /// [_onLivePositionReceived], cleared whenever the tracked trip changes
  /// or stops needing tracking.
  bool _hasLivePosition = false;

  /// In-flight action keys (see [TripActionKeys]) — replaced with a new
  /// set on every change, never mutated in place, so a
  /// `BlocSelector`/`context.select` on [TripsLoaded.busyActions] only
  /// rebuilds when the busy set actually changes. Carried into every
  /// freshly-emitted [TripsLoaded] alongside [_lastTrackingStatus] and
  /// [_hasLivePosition].
  Set<String> _busyActionKeys = const {};

  /// Requests location permission from the driver's current tap, before
  /// any Firestore read or inspection page can let the tap's user
  /// activation lapse — the "Start trip" button calls this first, so the
  /// browser's permission prompt is asked for from the gesture itself
  /// (see DriverTrackingRepository.requestPermissionFromUserGesture).
  /// Returns the permission that results; the caller decides whether to
  /// proceed. Delegates straight through — no state is emitted here.
  Future<LocationPermission> requestLocationPermissionFromUserGesture() =>
      _tracking.requestPermissionFromUserGesture();

  /// The trip id [_reconcileTracking] last started tracking for, so a
  /// still-active trip's GPS stream isn't torn down and rebuilt on every
  /// unrelated snapshot update (e.g. a boarding change). `null` means
  /// nothing should currently be tracked.
  String? _trackedTripId;

  Future<void> _onStarted(TripsStarted event, Emitter<TripsState> emit) async {
    emit(TripsLoading());

    await _subscription?.cancel();

    _subscription = _repository
        .watchMyTrips(schoolId: event.schoolId, driverId: event.driverId)
        .listen(
          (snapshot) => add(_TripsSnapshotReceived(snapshot)),
          onError: (Object error) =>
              add(_TripsSnapshotFailed(error.toString())),
        );
  }

  void _onSnapshot(_TripsSnapshotReceived event, Emitter<TripsState> emit) {
    emit(
      TripsLoaded(
        event.snapshot,
        trackingStatus: _lastTrackingStatus,
        hasLivePosition: _hasLivePosition,
        busyActions: _busyActionKeys,
      ),
    );
    unawaited(_reconcileTracking(event.snapshot));
  }

  void _onTrackingStatusChanged(
    _TrackingStatusChanged event,
    Emitter<TripsState> emit,
  ) {
    _lastTrackingStatus = event.status;
    final current = state;
    if (current is TripsLoaded) {
      emit(
        TripsLoaded(
          current.snapshot,
          trackingStatus: event.status,
          hasLivePosition: _hasLivePosition,
          busyActions: _busyActionKeys,
        ),
      );
    }
  }

  void _onLivePositionReceived(
    _LivePositionReceived event,
    Emitter<TripsState> emit,
  ) {
    if (_hasLivePosition) return;
    _hasLivePosition = true;
    final current = state;
    if (current is TripsLoaded) {
      if (_lastTrackingStatus.isPermissionProblem) {
        // The position that just landed proves the recorded permission
        // failure stale — the trip is being tracked now — so the carried
        // status moves to `tracking` with it. Without this, the next
        // snapshot would re-emit the stale failure and the permission
        // banner would come straight back.
        _lastTrackingStatus = DriverTrackingStatus.tracking;
      }
      emit(
        TripsLoaded(
          current.snapshot,
          trackingStatus: _lastTrackingStatus,
          hasLivePosition: true,
          busyActions: _busyActionKeys,
        ),
      );
    }
  }

  /// Makes the GPS stream match what the trip list actually says is
  /// happening, not just what the last button tap said. Without this, a
  /// driver's app process being recreated (Android killing and restoring
  /// it, or simply relaunching the app) mid-trip would redraw an
  /// `active`/`emergency` trip's UI correctly from Firestore but never
  /// restart the location stream that only ever starts in response to an
  /// explicit start/resume/emergency button press — silently leaving the
  /// trip looking tracked when it isn't. Also stops tracking if the
  /// tracked trip is no longer `active`/`emergency` (paused, completed, or
  /// cancelled by another client, e.g. an admin).
  ///
  /// Safe to call on every snapshot: only calls startTracking/stopTracking
  /// when which trip needs tracking has actually changed, and
  /// DriverTrackingRepository.startTracking already cancels any existing
  /// stream before starting a new one regardless.
  Future<void> _reconcileTracking(
    QuerySnapshot<Map<String, dynamic>> snapshot,
  ) async {
    final trips = snapshot.docs
        .map((doc) => SchoolTrip.fromMap(doc.id, doc.data()))
        .toList();
    final needsTracking = tripNeedingTracking(trips);

    if (needsTracking == null) {
      if (_trackedTripId != null) {
        _trackedTripId = null;
        unawaited(_tracking.stopTracking());
      }
      await _livePositionSubscription?.cancel();
      _livePositionSubscription = null;
      _hasLivePosition = false;
      return;
    }

    if (_trackedTripId == needsTracking.id) return;

    await _watchLivePosition(needsTracking);
    await _startTrackingForReconcile(needsTracking);
  }

  /// Watches the trip's own RTDB location node, so the first fix that
  /// lands clears a recorded permission failure (note 34) from whatever
  /// source it arrived. The watch stays even if starting the stream fails
  /// below: the failure is already reported on statusStream, and a
  /// position arriving anyway is still the signal clearing it. The old
  /// subscription is cancelled (and awaited) first, so a stale fix from a
  /// previous trip can never arrive after the switch and clear the new
  /// trip's signal by mistake.
  Future<void> _watchLivePosition(SchoolTrip trip) async {
    await _livePositionSubscription?.cancel();
    _hasLivePosition = false;
    _livePositionSubscription = _locations
        .watchTripPosition(schoolId: trip.schoolId, tripId: trip.id)
        .listen((position) {
          if (position != null) add(_LivePositionReceived());
        });
  }

  /// Starts the GPS stream for the trip reconcile found, recording the
  /// trip as tracked only once tracking genuinely started. The old code
  /// marked it first and never retried, so one denied permission left the
  /// trip looking tracked forever while nothing was broadcasting — and the
  /// next snapshot, seeing the same trip id, never tried again. A failure
  /// here is already reported on statusStream, so it is swallowed and the
  /// next snapshot retries.
  Future<void> _startTrackingForReconcile(SchoolTrip trip) async {
    try {
      await _tracking.startTracking(schoolId: trip.schoolId, tripId: trip.id);
      _trackedTripId = trip.id;
    } catch (_) {
      // Intentionally ignored — see above.
    }
  }

  void _onFailure(_TripsSnapshotFailed event, Emitter<TripsState> emit) {
    emit(TripsFailure(event.message));
  }

  /// Finds [tripId] within the bloc's own last-known snapshot — this list
  /// only ever contains trips already scoped to the signed-in driver (see
  /// TripsRepository.watchMyTrips), so a trip found here is guaranteed to
  /// be theirs before a single network call is made for it.
  SchoolTrip? _tripById(String tripId) {
    final current = state;
    if (current is! TripsLoaded) return null;
    for (final doc in current.snapshot.docs) {
      if (doc.id == tripId) return SchoolTrip.fromMap(doc.id, doc.data());
    }
    return null;
  }

  /// Runs one driver action, tracking it in [_busyActionKeys] while it is
  /// in flight so the UI can show a spinner on the exact button that was
  /// tapped instead of leaving it looking dead for the seconds a
  /// Firestore transaction takes (notes 3/4).
  ///
  /// A second event with the same [busyKey] arriving while the first is
  /// still running is dropped silently — the first tap is already doing
  /// the work, and running the same transaction twice only ever produced
  /// a spurious "invalid transition" error from the loser's server-side
  /// re-validation. Different keys are unaffected, so boarding one student
  /// never blocks boarding the next.
  ///
  /// Actions without a [busyKey] (stop-order changes) keep the old
  /// behaviour: they run with no busy tracking. The final emit is guarded
  /// by [isClosed] — an action that outlives the bloc (driver navigated
  /// away mid-transaction) must not crash on emit after close.
  Future<void> _runAction(
    Emitter<TripsState> emit,
    Future<void> Function() action, {
    String? busyKey,
  }) async {
    final current = state;
    final snapshot = current is TripsLoaded ? current.snapshot : null;
    if (snapshot == null) return;

    if (busyKey != null) {
      if (_busyActionKeys.contains(busyKey)) return;
      _busyActionKeys = {..._busyActionKeys, busyKey};
      if (!isClosed) {
        emit(
          TripsLoaded(
            snapshot,
            trackingStatus: _lastTrackingStatus,
            hasLivePosition: _hasLivePosition,
            busyActions: _busyActionKeys,
          ),
        );
      }
    }

    String? actionError;
    TripOperationError? actionErrorCode;
    try {
      await action();
    } on TripOperationException catch (e) {
      actionError = e.message;
      actionErrorCode = e.error;
    } catch (e) {
      actionError = e.toString();
    } finally {
      if (busyKey != null) {
        _busyActionKeys = _busyActionKeys
            .where((key) => key != busyKey)
            .toSet();
      }
      // The snapshot that arrived while the action ran (if any) is the
      // freshest one — but only re-emit while still loaded: a snapshot
      // failure mid-action already moved the bloc to TripsFailure, and
      // resurrecting a loaded state here would hide it. A keyless action
      // that succeeded emits nothing, exactly as before.
      final latest = state;
      if (!isClosed &&
          latest is TripsLoaded &&
          (busyKey != null || actionError != null)) {
        emit(
          TripsLoaded(
            latest.snapshot,
            actionError: actionError,
            actionErrorCode: actionErrorCode,
            trackingStatus: _lastTrackingStatus,
            hasLivePosition: _hasLivePosition,
            busyActions: _busyActionKeys,
          ),
        );
      }
    }
  }

  /// A fast, no-network rejection for a transition that's obviously
  /// invalid from what the bloc already has cached locally (e.g. tapping
  /// "Pause" a second time before the first pause's snapshot update has
  /// come back) — TripsRepository.updateStatus re-validates this again
  /// server-side inside a transaction regardless, so this is purely to
  /// avoid a pointless round trip and surface the same message instantly.
  bool _canTransitionLocally(String tripId, TripStatus next) {
    final trip = _tripById(tripId);
    return trip != null && trip.status.canTransitionTo(next);
  }

  Future<void> _onStartRequested(
    TripStartRequested event,
    Emitter<TripsState> emit,
  ) => _runAction(emit, () async {
    if (!event.alreadyStarting &&
        !_canTransitionLocally(event.tripId, TripStatus.starting)) {
      return;
    }
    // Tracking first, while the tap's user activation is still alive —
    // and before the trip leaves `scheduled`: on the web the permission
    // prompt only appears for a getCurrentPosition() call made from a
    // gesture, and a denied permission used to strand the trip in
    // `starting` with no way forward but "Continue starting". If this
    // throws, the trip simply stays scheduled and the driver can retry
    // from a fresh tap. (The RTDB location write needs no particular trip
    // status — see database.rules.json — so subscribing before the status
    // flips is safe.)
    await _tracking.startTracking(
      schoolId: event.schoolId,
      tripId: event.tripId,
      fromUserGesture: true,
    );
    if (!event.alreadyStarting) {
      await _repository.updateStatus(
        schoolId: event.schoolId,
        tripId: event.tripId,
        status: TripStatus.starting,
      );
    }
    await _repository.updateStatus(
      schoolId: event.schoolId,
      tripId: event.tripId,
      status: TripStatus.active,
      extra: {'startedAt': FieldValue.serverTimestamp()},
    );
    // Best-effort: a fresh nearest-neighbor pickup order for today's run.
    // Doesn't block starting the trip if it fails (no GPS fix yet, etc.) —
    // the driver can still set an order by hand from the trip screen.
    unawaited(
      _stopOrder.computeInitialOrder(
        schoolId: event.schoolId,
        tripId: event.tripId,
        routeId: event.routeId,
        direction: _tripById(event.tripId)?.direction ?? TripDirection.outbound,
      ),
    );
    AppAnalytics.logTripStarted(tripId: event.tripId);
    await _auditLog.recordSafely(
      schoolId: event.schoolId,
      action: AuditActions.tripStarted,
      entityType: 'trip',
      entityId: event.tripId,
      tripId: event.tripId,
    );
  }, busyKey: TripActionKeys.start);

  Future<void> _onStopOrderChanged(
    TripStopOrderChanged event,
    Emitter<TripsState> emit,
  ) => _runAction(emit, () async {
    await _stopOrder.setStopOrder(
      schoolId: event.schoolId,
      tripId: event.tripId,
      order: event.order,
    );
  });

  Future<void> _onStopOrderRecomputeRequested(
    TripStopOrderRecomputeRequested event,
    Emitter<TripsState> emit,
  ) => _runAction(emit, () async {
    await _stopOrder.computeInitialOrder(
      schoolId: event.schoolId,
      tripId: event.tripId,
      routeId: event.routeId,
      direction: event.direction,
    );
  });

  Future<void> _onStudentBoarded(
    TripStudentBoarded event,
    Emitter<TripsState> emit,
  ) => _runAction(emit, () async {
    try {
      await _stopOrder.markBoarded(
        schoolId: event.schoolId,
        tripId: event.tripId,
        studentId: event.studentId,
      );
    } on TripOperationException catch (e) {
      // Production hardening: a capacity rejection is itself an
      // operationally meaningful event (a driver kept trying to over-board
      // a bus) worth a durable record, not just a snackbar that vanishes —
      // logged before rethrowing so `_runAction`'s existing catch still
      // handles the driver-facing error exactly as before.
      if (e.error == TripOperationError.busCapacityExceeded) {
        await _auditLog.recordSafely(
          schoolId: event.schoolId,
          action: AuditActions.boardingRejectedCapacity,
          entityType: 'trip',
          entityId: event.tripId,
          tripId: event.tripId,
          studentId: event.studentId,
        );
      }
      rethrow;
    }
    AppAnalytics.logStudentBoarded(tripId: event.tripId);
    await _auditLog.recordSafely(
      schoolId: event.schoolId,
      action: AuditActions.studentBoarded,
      entityType: 'trip',
      entityId: event.tripId,
      tripId: event.tripId,
      studentId: event.studentId,
    );
  }, busyKey: TripActionKeys.board(event.studentId));

  Future<void> _onStudentDroppedOff(
    TripStudentDroppedOff event,
    Emitter<TripsState> emit,
  ) => _runAction(emit, () async {
    await _stopOrder.markDroppedOff(
      schoolId: event.schoolId,
      tripId: event.tripId,
      studentId: event.studentId,
    );
    AppAnalytics.logStudentDroppedOff(tripId: event.tripId);
    await _auditLog.recordSafely(
      schoolId: event.schoolId,
      action: AuditActions.studentDroppedOff,
      entityType: 'trip',
      entityId: event.tripId,
      tripId: event.tripId,
      studentId: event.studentId,
    );
  }, busyKey: TripActionKeys.dropOff(event.studentId));

  Future<void> _onStudentsDroppedOff(
    TripStudentsDroppedOff event,
    Emitter<TripsState> emit,
  ) => _runAction(emit, () async {
    // Sequential on purpose — see [TripStudentsDroppedOff]. A student whose
    // drop-off genuinely fails must not silently take the rest of the batch
    // down with it, so each one is attempted and the first failure is
    // rethrown only after the others have had their turn.
    Object? firstError;
    StackTrace? firstStackTrace;
    for (final studentId in event.studentIds) {
      try {
        await _stopOrder.markDroppedOff(
          schoolId: event.schoolId,
          tripId: event.tripId,
          studentId: studentId,
        );
        AppAnalytics.logStudentDroppedOff(tripId: event.tripId);
        await _auditLog.recordSafely(
          schoolId: event.schoolId,
          action: AuditActions.studentDroppedOff,
          entityType: 'trip',
          entityId: event.tripId,
          tripId: event.tripId,
          studentId: studentId,
        );
      } catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStackTrace!);
    }
  }, busyKey: TripActionKeys.dropOffAll);

  Future<void> _onPauseRequested(
    TripPauseRequested event,
    Emitter<TripsState> emit,
  ) => _runAction(emit, () async {
    if (!_canTransitionLocally(event.tripId, TripStatus.paused)) return;
    await _repository.updateStatus(
      schoolId: event.schoolId,
      tripId: event.tripId,
      status: TripStatus.paused,
      extra: {'pausedAt': FieldValue.serverTimestamp()},
    );
    await _tracking.stopTracking();
    await _auditLog.recordSafely(
      schoolId: event.schoolId,
      action: AuditActions.tripPaused,
      entityType: 'trip',
      entityId: event.tripId,
      tripId: event.tripId,
    );
  }, busyKey: TripActionKeys.pause);

  Future<void> _onResumeRequested(
    TripResumeRequested event,
    Emitter<TripsState> emit,
  ) => _runAction(emit, () async {
    if (!_canTransitionLocally(event.tripId, TripStatus.active)) return;
    // Same order as starting: tracking first, from the Resume tap's own
    // gesture, so a denied permission leaves the trip paused (retryable)
    // instead of active-but-not-broadcasting.
    await _tracking.startTracking(
      schoolId: event.schoolId,
      tripId: event.tripId,
      fromUserGesture: true,
    );
    await _repository.updateStatus(
      schoolId: event.schoolId,
      tripId: event.tripId,
      status: TripStatus.active,
      extra: {'resumedAt': FieldValue.serverTimestamp()},
    );
    await _auditLog.recordSafely(
      schoolId: event.schoolId,
      action: AuditActions.tripResumed,
      entityType: 'trip',
      entityId: event.tripId,
      tripId: event.tripId,
    );
  }, busyKey: TripActionKeys.resume);

  Future<void> _onCompleteRequested(
    TripCompleteRequested event,
    Emitter<TripsState> emit,
  ) => _runAction(emit, () async {
    if (!_canTransitionLocally(event.tripId, TripStatus.completed)) return;
    await _repository.updateStatus(
      schoolId: event.schoolId,
      tripId: event.tripId,
      status: TripStatus.completed,
      extra: {'completedAt': FieldValue.serverTimestamp()},
    );
    await _tracking.stopTracking();
    await _tracking.clearLocation(
      schoolId: event.schoolId,
      tripId: event.tripId,
    );
    AppAnalytics.logTripCompleted(tripId: event.tripId);
    await _auditLog.recordSafely(
      schoolId: event.schoolId,
      action: AuditActions.tripCompleted,
      entityType: 'trip',
      entityId: event.tripId,
      tripId: event.tripId,
    );
  }, busyKey: TripActionKeys.complete);

  Future<void> _onEmergencyRequested(
    TripEmergencyRequested event,
    Emitter<TripsState> emit,
  ) => _runAction(emit, () async {
    if (!_canTransitionLocally(event.tripId, TripStatus.emergency)) return;
    // Creates the emergency record and flips the trip's status to
    // TripStatus.emergency together, atomically — see
    // EmergenciesRepository.createEmergency. Both driver-facing paths (the
    // type+notes dialog and the one-tap hold-to-send SOS) land here, so
    // there is exactly one place an emergency is ever raised from.
    final emergencyId = await _emergencies.createEmergency(
      schoolId: event.schoolId,
      tripId: event.tripId,
      type: event.emergencyType,
      driverNote: event.driverNote,
    );
    // The emergency document above is the authoritative record; this is its
    // entry in the school-wide audit trail. Its failure is deliberately
    // swallowed: an SOS that was genuinely raised must never be reported
    // back to the driver as having failed because a secondary, immutable
    // copy of it didn't write. Unlike the batched audit writes in the
    // inspection/incident/verification repositories, this one can't be made
    // atomic with the thing it records — createEmergency already runs in
    // its own transaction.
    try {
      await _auditLog.record(
        schoolId: event.schoolId,
        action: AuditActions.emergencyRaised,
        entityType: 'emergency',
        entityId: emergencyId,
        tripId: event.tripId,
        metadata: {'type': event.emergencyType.value},
      );
    } catch (_) {
      // Intentionally ignored — see above.
    }
    // Make sure tracking is live during an emergency even if the trip was
    // paused (and therefore not currently broadcasting) beforehand.
    await _tracking.startTracking(
      schoolId: event.schoolId,
      tripId: event.tripId,
      fromUserGesture: true,
    );
    AppAnalytics.logEmergencyCreated(
      tripId: event.tripId,
      emergencyType: event.emergencyType.value,
    );
  }, busyKey: TripActionKeys.emergency);

  Future<void> _onCancelRequested(
    TripCancelRequested event,
    Emitter<TripsState> emit,
  ) => _runAction(emit, () async {
    if (!_canTransitionLocally(event.tripId, TripStatus.cancelled)) return;
    await _repository.updateStatus(
      schoolId: event.schoolId,
      tripId: event.tripId,
      status: TripStatus.cancelled,
      extra: {
        'cancelledAt': FieldValue.serverTimestamp(),
        if (event.reason != null) 'cancelReason': event.reason,
      },
    );
    await _tracking.stopTracking();
    await _tracking.clearLocation(
      schoolId: event.schoolId,
      tripId: event.tripId,
    );
    await _auditLog.recordSafely(
      schoolId: event.schoolId,
      action: AuditActions.tripCancelled,
      entityType: 'trip',
      entityId: event.tripId,
      tripId: event.tripId,
      metadata: {if (event.reason != null) 'reason': event.reason},
    );
  }, busyKey: TripActionKeys.cancel);

  @override
  Future<void> close() async {
    await _subscription?.cancel();
    await _trackingStatusSubscription?.cancel();
    await _livePositionSubscription?.cancel();
    _trackedTripId = null;
    await _tracking.dispose();
    return super.close();
  }
}
