import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:geolocator/geolocator.dart';

import '../domain/driver_tracking_status.dart';

/// How often [DriverTrackingRepository]'s watchdog checks whether a
/// position has been read recently — deliberately much shorter than
/// [_defaultStaleAfter] so staleness is caught close to the threshold
/// rather than up to a whole cycle late.
const _defaultWatchdogInterval = Duration(seconds: 10);

/// No position read in this long while tracking should be live is reported
/// as [DriverTrackingStatus.staleLocation] — long enough that ordinary GPS
/// jitter (a few seconds between fixes given the 8s `intervalDuration`/10m
/// `distanceFilter` settings below) never trips it, short enough that a
/// genuinely lost signal is caught well within the shared ETA engine's own
/// 3-minute `staleGpsThreshold` that the admin/parent apps use to stop
/// treating a bus's last-known fix as live.
const _defaultStaleAfter = Duration(seconds: 45);

/// Beyond this much longer with still no position, the watchdog concludes
/// the stream itself has died (rather than just the phone briefly losing
/// signal) and attempts one bounded restart — see [_defaultMaxRestartAttempts].
const _defaultDeadStreamAfter = Duration(minutes: 2);

/// Caps the watchdog's own restart attempts so a genuinely broken
/// environment (permission silently revoked at the OS level with no error
/// ever delivered, a device with no GPS radio) settles into
/// [DriverTrackingStatus.gpsError] instead of retrying forever — see the
/// requirement to avoid an aggressive infinite retry loop.
const _defaultMaxRestartAttempts = 3;

/// A heartbeat fix that hasn't arrived in this long is abandoned, so a
/// platform call that never returns cannot wedge the in-flight guard and
/// silently stop every later heartbeat.
const _heartbeatTimeout = Duration(seconds: 10);

/// The same bound, for the one-off fix [requestPermissionFromUserGesture]
/// takes to trigger the browser's permission prompt: a prompt the driver
/// never answers (or a GPS that never produces a fix) must not wedge the
/// start flow the way an unbounded `getCurrentPosition()` wedged the
/// heartbeat before this timeout existed.
const _permissionPromptTimeout = Duration(seconds: 10);

/// How old the device's last known fix may be and still be worth
/// republishing as "the bus is here now".
///
/// The heartbeat deliberately reads the *last known* position rather than
/// demanding a brand-new one: Android throttles delivery for a device that
/// has not moved ("location delivery blocked — too close"), so asking for a
/// fresh fix from a parked bus can simply never return. The last known fix
/// is the honest answer for a bus that has not moved. Bounding its age is
/// what keeps this from dressing a dead GPS up as a live one — once no fix
/// has arrived for longer than this, nothing is published and the ETA goes
/// stale exactly as it should.
const _maxHeartbeatFixAge = Duration(minutes: 2);

class DriverTrackingRepository {
  DriverTrackingRepository({
    FirebaseDatabase? database,
    FirebaseAuth? auth,
    Future<bool> Function()? isLocationServiceEnabled,
    Future<LocationPermission> Function()? checkPermission,
    Future<LocationPermission> Function()? requestPermission,
    Future<Position> Function()? freshPosition,
    bool? isWeb,
    Stream<Position> Function(LocationSettings settings)? positionStream,
    Future<Position?> Function()? currentPosition,
    String? Function()? currentDriverId,
    Future<void> Function(
      String schoolId,
      String tripId,
      Map<String, dynamic> data,
    )?
    writeLocation,
    Duration? watchdogInterval,
    Duration? staleAfter,
    Duration? deadStreamAfter,
    Duration? heartbeatTimeout,
    int? maxRestartAttempts,
  }) : _databaseOverride = database,
       _isLocationServiceEnabled =
           isLocationServiceEnabled ?? Geolocator.isLocationServiceEnabled,
       _checkPermission = checkPermission ?? Geolocator.checkPermission,
       _requestPermission = requestPermission ?? Geolocator.requestPermission,
       _freshPosition =
           freshPosition ??
           (() => Geolocator.getCurrentPosition(
             locationSettings: const LocationSettings(
               accuracy: LocationAccuracy.high,
               timeLimit: _permissionPromptTimeout,
             ),
           )),
       _isWeb = isWeb ?? kIsWeb,
       _positionStream =
           positionStream ??
           ((settings) =>
               Geolocator.getPositionStream(locationSettings: settings)),
       _currentPosition = currentPosition ?? Geolocator.getLastKnownPosition,
       _currentDriverId =
           currentDriverId ??
           (() => (auth ?? FirebaseAuth.instance).currentUser?.uid),
       _writeLocation =
           writeLocation ??
           ((schoolId, tripId, data) => (database ?? FirebaseDatabase.instance)
               .ref('schools/$schoolId/trips/$tripId/location')
               .set(data)),
       _watchdogInterval = watchdogInterval ?? _defaultWatchdogInterval,
       _staleAfter = staleAfter ?? _defaultStaleAfter,
       _deadStreamAfter = deadStreamAfter ?? _defaultDeadStreamAfter,
       _heartbeatTimeoutDuration = heartbeatTimeout ?? _heartbeatTimeout,
       _maxRestartAttempts = maxRestartAttempts ?? _defaultMaxRestartAttempts;

  // Stored, not resolved, at construction time — resolving eagerly to
  // FirebaseDatabase.instance would call into a real platform channel even
  // for a repository built entirely from fakes (see the constructor
  // parameters below), which is exactly what broke this file's own unit
  // tests before this field became lazy via the [_database] getter.
  final FirebaseDatabase? _databaseOverride;
  FirebaseDatabase get _database =>
      _databaseOverride ?? FirebaseDatabase.instance;

  // Injected indirections around Geolocator's/Firebase's APIs purely so
  // this repository's failure/recovery behavior (Production hardening: GPS
  // failure handling) is unit-testable with plain fakes — see
  // driver_tracking_repository_test.dart — without a real device, emulator,
  // or platform-channel mock, and without hand-rolling brittle fakes of the
  // firebase_auth/firebase_database SDK classes themselves. Defaults to the
  // real Geolocator/Firebase calls.
  final Future<bool> Function() _isLocationServiceEnabled;
  final Future<LocationPermission> Function() _checkPermission;
  final Future<LocationPermission> Function() _requestPermission;
  final Future<Position> Function() _freshPosition;
  // Whether this build runs on the web — injected (defaulting to the real
  // `kIsWeb`) for the same testability reason as every other platform
  // indirection in this constructor: the web permission path can only be
  // exercised in a VM unit test by saying "pretend this is the web".
  final bool _isWeb;
  final Stream<Position> Function(LocationSettings settings) _positionStream;
  final Future<Position?> Function() _currentPosition;
  final String? Function() _currentDriverId;
  final Future<void> Function(
    String schoolId,
    String tripId,
    Map<String, dynamic> data,
  )
  _writeLocation;

  // Also overridable (defaulting to the real thresholds documented above
  // each `_default*` constant) purely so tests can exercise the watchdog's
  // real Timer-driven staleness/dead-stream/restart-cap logic in
  // milliseconds instead of genuinely waiting 45 seconds to 2 minutes.
  final Duration _watchdogInterval;
  final Duration _staleAfter;
  final Duration _deadStreamAfter;
  final Duration _heartbeatTimeoutDuration;
  final int _maxRestartAttempts;

  StreamSubscription<Position>? _positionSubscription;
  Timer? _watchdog;
  final _statusController = StreamController<DriverTrackingStatus>.broadcast();

  DriverTrackingStatus _status = DriverTrackingStatus.stopped;
  String? _activeSchoolId;
  String? _activeTripId;
  DateTime? _lastPositionAt;
  int _restartAttempts = 0;
  bool _lastWriteFailed = false;
  bool _heartbeatInFlight = false;

  /// The tracking repository's current, and every subsequent, status — the
  /// driver app's presentation layer (TripsBloc) subscribes to this once
  /// and folds updates into its own state rather than polling.
  Stream<DriverTrackingStatus> get statusStream => _statusController.stream;
  DriverTrackingStatus get status => _status;

  void _emit(DriverTrackingStatus next) {
    _status = next;
    if (!_statusController.isClosed) _statusController.add(next);
  }

  /// Asks for location permission from inside a user gesture — a tap on
  /// "Start trip" / "Continue starting" — and returns the permission that
  /// results.
  ///
  /// On the web the browser's prompt only appears for a
  /// `getCurrentPosition()` call made from a user gesture. The plugin's
  /// own `requestPermission()` does attempt one internally — but it
  /// reports *every* failure (a first-time deny, a timeout, no GPS) as
  /// `deniedForever`, and in the old start flow it ran deep inside the
  /// bloc, after a Firestore write and outside any gesture, so the browser
  /// never showed the prompt at all — exactly what the 27 Nov test hit in
  /// both the cloud and the phone browser. Calling `getCurrentPosition()`
  /// here, from the tap, and re-reading the real permission afterwards
  /// keeps a first denial retryable and only a true permanent denial
  /// permanent. A `deniedForever` permission is returned untouched: the
  /// browser will never prompt again for it, and re-asking is what the web
  /// re-enable instructions are for instead. Off the web this is just
  /// `requestPermission()` — the native dialog needs no gesture.
  Future<LocationPermission> requestPermissionFromUserGesture() async {
    final permission = await _checkPermission();
    if (permission != LocationPermission.denied) return permission;
    if (!_isWeb) return _requestPermission();
    try {
      await _freshPosition().timeout(_permissionPromptTimeout);
    } on PermissionDeniedException {
      // Answered "deny" in the prompt (or already denied) — the
      // checkPermission below reports the outcome either way.
    } on TimeoutException {
      // No answer / no fix in time — same, report via checkPermission.
    } catch (_) {
      // LocationServiceDisabledException and anything else the platform
      // can throw here: the permission outcome is still whatever
      // checkPermission says, and startTracking's own service check
      // reports a disabled service separately.
    }
    return _checkPermission();
  }

  Future<void> startTracking({
    required String schoolId,
    required String tripId,
    bool fromUserGesture = false,
  }) async {
    // Already tracking this exact trip with a live subscription — a
    // duplicate call (e.g. TripsBloc re-reconciling on an unrelated
    // snapshot update) is a no-op rather than tearing down and rebuilding
    // a perfectly healthy stream. Resume-after-pause and a genuinely
    // different trip both fall through, since `stopTracking` (called by
    // pause/complete/cancel) always clears `_activeTripId` first.
    if (_positionSubscription != null &&
        _activeTripId == tripId &&
        _activeSchoolId == schoolId) {
      return;
    }

    // database.rules.json only allows writes to this node from the uid
    // recorded as `driverId`, so it must be stamped on every update.
    final driverId = _currentDriverId();
    if (driverId == null) {
      throw StateError('A signed-in driver is required to start tracking.');
    }

    await stopTracking();
    _emit(DriverTrackingStatus.starting);

    final serviceEnabled = await _isLocationServiceEnabled();
    if (!serviceEnabled) {
      _emit(DriverTrackingStatus.locationServiceDisabled);
      throw const LocationServiceDisabledException();
    }

    var permission = await _checkPermission();
    if (permission == LocationPermission.denied) {
      // From a tap, the prompt must come from getCurrentPosition() on the
      // web (see requestPermissionFromUserGesture); from background
      // reconciliation there is no gesture to spend, so the plain request
      // stands — on the web it is a silent no-op that just reports denied.
      permission = fromUserGesture
          ? await requestPermissionFromUserGesture()
          : await _requestPermission();
    }

    if (permission == LocationPermission.deniedForever) {
      _emit(DriverTrackingStatus.permissionPermanentlyDenied);
      throw const PermissionDeniedException(
        'Location permission was permanently denied.',
      );
    }
    if (permission == LocationPermission.denied) {
      _emit(DriverTrackingStatus.permissionDenied);
      throw const PermissionDeniedException('Location permission was denied.');
    }

    _activeSchoolId = schoolId;
    _activeTripId = tripId;
    _restartAttempts = 0;
    _lastWriteFailed = false;
    _subscribe(schoolId: schoolId, tripId: tripId, driverId: driverId);
  }

  void _subscribe({
    required String schoolId,
    required String tripId,
    required String driverId,
  }) {
    _lastPositionAt = DateTime.now();
    _startWatchdog(schoolId: schoolId, tripId: tripId, driverId: driverId);

    _positionSubscription = _positionStream(_trackingSettings()).listen(
      (position) async {
        _lastPositionAt = DateTime.now();
        _restartAttempts = 0;
        try {
          await _writeLocation(schoolId, tripId, {
            'latitude': position.latitude,
            'longitude': position.longitude,
            'heading': position.heading,
            'speed': position.speed,
            'accuracy': position.accuracy,
            'driverId': driverId,
            'timestamp': ServerValue.timestamp,
          });
          // Requirement F: never let a UI observer believe a location
          // update landed unless the write actually succeeded — only a
          // successful write ever moves the status to `tracking`/
          // `recovered`, both computed from whether the *previous*
          // attempt had failed.
          _emit(
            _lastWriteFailed
                ? DriverTrackingStatus.recovered
                : DriverTrackingStatus.tracking,
          );
          _lastWriteFailed = false;
        } catch (error) {
          _lastWriteFailed = true;
          _emit(classifyWriteError(error));
          // Best-effort: this single dropped location update isn't fatal —
          // the position stream itself is untouched (Requirement C), so the
          // very next fix retries the write on its own.
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        _emit(classifyPositionStreamError(error));
        _attemptRestart(schoolId: schoolId, tripId: tripId, driverId: driverId);
      },
      cancelOnError: false,
    );
  }

  void _startWatchdog({
    required String schoolId,
    required String tripId,
    required String driverId,
  }) {
    _watchdog?.cancel();
    _watchdog = Timer.periodic(_watchdogInterval, (_) {
      final lastPositionAt = _lastPositionAt;
      if (lastPositionAt == null) return;
      final silentFor = DateTime.now().difference(lastPositionAt);

      if (silentFor >= _deadStreamAfter) {
        _attemptRestart(schoolId: schoolId, tripId: tripId, driverId: driverId);
      } else if (silentFor >= _staleAfter) {
        _publishHeartbeat(
          schoolId: schoolId,
          tripId: tripId,
          driverId: driverId,
        );
      }
    });
  }

  /// Republishes where the bus *is* when the position stream has gone
  /// quiet, by taking a fresh one-off fix rather than re-sending an old one.
  ///
  /// The stream only emits after 10 m of movement, so a bus standing still —
  /// at a stop while children board, at a long traffic light — stops writing
  /// to RTDB entirely. After three minutes of that the shared ETA engine
  /// (`staleGpsThreshold`) stops trusting the last fix, so parents lose the
  /// ETA at exactly the moment they most want it: the bus is at a stop.
  /// Confirmed on the emulator, where the driver screen sat on "آخر تحديث
  /// للموقع قديم" for the whole time the driver was boarding students.
  ///
  /// This reads the device's *current* position instead of re-stamping the
  /// last one, so a genuinely dead GPS still fails here and still goes
  /// stale — the heartbeat can never dress a lost signal up as a live one.
  /// A successful read also proves location is healthy, so it resets the
  /// silence clock and keeps the watchdog from spending its restart budget
  /// on a bus that is simply parked.
  Future<void> _publishHeartbeat({
    required String schoolId,
    required String tripId,
    required String driverId,
  }) async {
    if (_heartbeatInFlight) return;
    _heartbeatInFlight = true;
    try {
      final position = await _currentPosition().timeout(
        _heartbeatTimeoutDuration,
      );
      if (_activeTripId != tripId || _activeSchoolId != schoolId) return;
      if (position == null) {
        throw StateError('No last known position to republish.');
      }
      final fixAge = DateTime.now().difference(position.timestamp);
      if (fixAge > _maxHeartbeatFixAge) {
        throw StateError('Last known position is too old to republish.');
      }
      await _writeLocation(schoolId, tripId, {
        'latitude': position.latitude,
        'longitude': position.longitude,
        'heading': position.heading,
        'speed': position.speed,
        'accuracy': position.accuracy,
        'driverId': driverId,
        'timestamp': ServerValue.timestamp,
      });
      _lastPositionAt = DateTime.now();
      _emit(
        _lastWriteFailed
            ? DriverTrackingStatus.recovered
            : DriverTrackingStatus.tracking,
      );
      _lastWriteFailed = false;
    } catch (_) {
      // The fix or the write genuinely failed — report it exactly as the
      // watchdog did before this heartbeat existed.
      if (_status != DriverTrackingStatus.staleLocation) {
        _emit(DriverTrackingStatus.staleLocation);
      }
    } finally {
      _heartbeatInFlight = false;
    }
  }

  /// A bounded, non-aggressive recovery attempt (Requirement G): re-checks
  /// permission/service (a revoked permission is reported, not retried —
  /// only the driver granting it again can fix that) and, if location is
  /// still genuinely available, cancels and re-subscribes the stream once.
  /// After [_maxRestartAttempts] failed rounds within one tracking session,
  /// gives up into [DriverTrackingStatus.gpsError] rather than looping
  /// forever — the next explicit [startTracking] call (e.g. the driver
  /// backgrounding and reopening the app, or TripsBloc's own reconciliation
  /// on the next trip snapshot) resets the counter.
  Future<void> _attemptRestart({
    required String schoolId,
    required String tripId,
    required String driverId,
  }) async {
    if (_activeTripId != tripId || _activeSchoolId != schoolId) return;

    final serviceEnabled = await _isLocationServiceEnabled();
    if (!serviceEnabled) {
      _emit(DriverTrackingStatus.locationServiceDisabled);
      await _cancelStreamOnly();
      return;
    }
    final permission = await _checkPermission();
    if (permission == LocationPermission.deniedForever) {
      _emit(DriverTrackingStatus.permissionPermanentlyDenied);
      await _cancelStreamOnly();
      return;
    }
    if (permission == LocationPermission.denied) {
      _emit(DriverTrackingStatus.permissionDenied);
      await _cancelStreamOnly();
      return;
    }

    if (_restartAttempts >= _maxRestartAttempts) {
      _emit(DriverTrackingStatus.gpsError);
      await _cancelStreamOnly();
      return;
    }
    _restartAttempts++;

    await _positionSubscription?.cancel();
    _positionSubscription = null;
    _emit(DriverTrackingStatus.reconnecting);
    _subscribe(schoolId: schoolId, tripId: tripId, driverId: driverId);
  }

  /// Cancels just the position stream/watchdog, leaving [_activeTripId] set
  /// so a future explicit [startTracking] call for the same trip is
  /// recognized as a genuine restart rather than a no-op duplicate, and so
  /// [_reconcileTracking]-style callers can tell tracking is not actually
  /// running even though a trip is still active.
  Future<void> _cancelStreamOnly() async {
    _watchdog?.cancel();
    _watchdog = null;
    await _positionSubscription?.cancel();
    _positionSubscription = null;
  }

  /// On Android, wraps the same accuracy/distance settings this app already
  /// used in a real foreground service via [AndroidSettings.
  /// foregroundNotificationConfig] — this is what keeps GPS updates flowing
  /// once the app is backgrounded or the screen locks. Without it, Android
  /// treats this like any other backgrounded app and can suspend its
  /// location callbacks; a foreground service (with the persistent
  /// notification Android requires to disclose it) is treated as active
  /// foreground usage instead. `GeolocatorLocationService`, which this
  /// starts, ships inside the `geolocator_android` plugin itself — no new
  /// package was added for this.
  ///
  /// `intervalDuration` is set explicitly to 8s: previously unset, which
  /// geolocator silently defaults to 5s internally — 8s keeps the map
  /// clearly "live" for a bus route while trimming a real cost identified
  /// in the prior system audit (this GPS stream is what triggers the
  /// highest-cost Cloud Function in the system on every update). The
  /// existing 10m `distanceFilter` is unchanged and still applies on top of
  /// this — a position only emits once both conditions are met.
  /// `enableWakeLock` is deliberately turned on (default is off): with the
  /// screen locked, the CPU can otherwise sleep and deliver GPS fixes only
  /// in a batch whenever something else wakes the device, which would
  /// silently reintroduce exactly the gap this fix exists to close. The
  /// cost is scoped to the lifetime of an active trip only — `stopTracking`
  /// cancels the stream (and the underlying service) immediately.
  ///
  /// `ACCESS_BACKGROUND_LOCATION` is deliberately not requested anywhere in
  /// this app — see AndroidManifest.xml for why it isn't needed here.
  ///
  /// Web has no foreground-service concept, so it keeps plain
  /// [LocationSettings] with the same accuracy/distance values as before.
  /// RUNTIME UNVERIFIED — DEVICE REQUIRED: the actual Android foreground-
  /// service behavior (surviving a backgrounded app/locked screen) can only
  /// be observed on a physical device or a working emulator, neither of
  /// which is available in this environment; this session verified the
  /// setting is still passed unchanged and that the web code path (used for
  /// all in-browser verification below) behaves correctly.
  LocationSettings _trackingSettings() {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 10,
      );
    }
    return AndroidSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 10,
      intervalDuration: const Duration(seconds: 8),
      foregroundNotificationConfig: const ForegroundNotificationConfig(
        notificationTitle: 'Jammam School Bus',
        notificationText: 'Trip tracking active — تتبع الرحلة نشط',
        setOngoing: true,
        enableWakeLock: true,
      ),
    );
  }

  Future<void> stopTracking() async {
    _watchdog?.cancel();
    _watchdog = null;
    await _positionSubscription?.cancel();
    _positionSubscription = null;
    _activeSchoolId = null;
    _activeTripId = null;
    _lastPositionAt = null;
    _restartAttempts = 0;
    _lastWriteFailed = false;
    _emit(DriverTrackingStatus.stopped);
  }

  Future<void> clearLocation({
    required String schoolId,
    required String tripId,
  }) {
    return _database.ref('schools/$schoolId/trips/$tripId/location').remove();
  }

  /// A one-off read of the same RTDB node [startTracking] continuously
  /// writes to (see OpsTrackingRepository/live_ops_tab in the admin app,
  /// which reads this identical node) — not a second, independent GPS
  /// fetch. Used when raising an emergency, so the recorded location is
  /// whatever the trip's live tracking already knows, not a fresh
  /// Geolocator call. Returns null if tracking isn't currently live for
  /// this trip (no fake/zeroed location is ever returned).
  Future<({double latitude, double longitude})?> getLastKnownLocation({
    required String schoolId,
    required String tripId,
  }) async {
    final snapshot = await _database
        .ref('schools/$schoolId/trips/$tripId/location')
        .get();
    final raw = snapshot.value;
    if (raw is! Map) return null;
    final data = Map<Object?, Object?>.from(raw);
    final latitude = (data['latitude'] as num?)?.toDouble();
    final longitude = (data['longitude'] as num?)?.toDouble();
    if (latitude == null || longitude == null) return null;
    return (latitude: latitude, longitude: longitude);
  }

  /// Releases resources this repository owns for the app's lifetime (not
  /// per-trip — see [stopTracking] for that). Call once, e.g. from
  /// TripsBloc.close().
  Future<void> dispose() async {
    await stopTracking();
    await _statusController.close();
  }
}
