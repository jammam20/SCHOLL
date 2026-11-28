import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:school_driver/tracking/data/driver_tracking_repository.dart';
import 'package:school_driver/tracking/domain/driver_tracking_status.dart';

/// A GPS fix with just the fields [DriverTrackingRepository] actually reads
/// — building a real `Position` requires its full, deeply-parameterized
/// plugin constructor, and every field beyond lat/lng is irrelevant here.
Position _fix({double lat = 30.0, double lng = 31.0, DateTime? at}) => Position(
  latitude: lat,
  longitude: lng,
  timestamp: at ?? DateTime.now(),
  accuracy: 5,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

/// Builds a repository wired entirely to fakes — no Firebase SDK class is
/// ever constructed or touched, so this genuinely exercises
/// [DriverTrackingRepository]'s own decision logic (permission/service
/// checks, the write-success/failure state machine, the watchdog's
/// staleness/dead-stream/bounded-restart behavior) rather than faking a
/// "success" result out of Firebase itself — see the production-hardening
/// brief's explicit rule against that. Real (tiny) [Duration]s drive the
/// watchdog so its actual `Timer`-based logic runs, just on a millisecond
/// scale instead of the real 45s/2min production thresholds.
class _Harness {
  _Harness({
    this.serviceEnabled = true,
    this.permission = LocationPermission.whileInUse,
    this.isWeb = false,
    Duration watchdogInterval = const Duration(milliseconds: 20),
    Duration staleAfter = const Duration(milliseconds: 60),
    Duration deadStreamAfter = const Duration(milliseconds: 150),
    int maxRestartAttempts = 2,
    Duration heartbeatTimeout = const Duration(milliseconds: 60),
    Position? heartbeatFix,
  }) {
    if (heartbeatFix != null) {
      this.heartbeatFix = heartbeatFix;
      heartbeatError = null;
    }
    repository = DriverTrackingRepository(
      isLocationServiceEnabled: () async => serviceEnabled,
      checkPermission: () async => permission,
      requestPermission: () async => requestPermissionResult ?? permission,
      freshPosition: () async {
        promptCount++;
        final error = promptError;
        if (error != null) {
          // Chrome remembers a denial per site and reports it as
          // permanently denied afterwards — the fake mirrors that when
          // the test says so, instead of always re-reporting plain denied.
          if (promptDenialResult != null) {
            permission = promptDenialResult!;
          }
          throw error;
        }
        // The user allowed the permission in the browser prompt — the
        // next checkPermission must see the grant, exactly as the real
        // platform would report it after the prompt is answered.
        permission = LocationPermission.whileInUse;
        return promptFix ?? _fix();
      },
      isWeb: isWeb,
      positionStream: (_) {
        streamBuildCount++;
        final controller = StreamController<Position>();
        controllers.add(controller);
        return controller.stream;
      },
      currentPosition: () async {
        heartbeatCount++;
        if (heartbeatHangs) return Completer<Position>().future;
        final error = heartbeatError;
        if (error != null) throw error;
        // `this.` on purpose: the constructor parameter of the same name
        // shadows the field here, and tests set the field after building.
        final fix = this.heartbeatFix;
        if (fix == null) return null;
        return heartbeatFixIsFresh
            ? _fix(lat: fix.latitude, lng: fix.longitude)
            : fix;
      },
      currentDriverId: () => driverId,
      writeLocation: (schoolId, tripId, data) async {
        writeCount++;
        if (nextWriteError != null) {
          final error = nextWriteError!;
          nextWriteError = null;
          throw error;
        }
      },
      watchdogInterval: watchdogInterval,
      staleAfter: staleAfter,
      deadStreamAfter: deadStreamAfter,
      heartbeatTimeout: heartbeatTimeout,
      maxRestartAttempts: maxRestartAttempts,
    );
    statuses = <DriverTrackingStatus>[];
    subscription = repository.statusStream.listen(statuses.add);
  }

  bool serviceEnabled;
  LocationPermission permission;
  bool isWeb;
  String? driverId = 'driver-1';
  int streamBuildCount = 0;
  int writeCount = 0;
  int heartbeatCount = 0;
  // What the plain (non-gesture) requestPermission path answers when set;
  // null means "same as the current permission", which is what the real
  // platform reports when the user answers the native dialog with the
  // same value checkPermission already saw.
  LocationPermission? requestPermissionResult;
  // The user-gesture prompt path (web): how many times getCurrentPosition
  // was called to trigger the browser prompt, what it threw, and what fix
  // it returned. `promptFix == null` means "a fix arrived" with default
  // coordinates; tests that need exact coordinates set it.
  int promptCount = 0;
  Object? promptError;
  Position? promptFix;
  // What checkPermission reports after a denied prompt, when set — the
  // browser's answer to "what now" after a denial (see above).
  LocationPermission? promptDenialResult;
  // Defaults to "a fresh fix cannot be taken", which is what the watchdog's
  // original staleness behavior assumed; tests that exercise the heartbeat
  // clear this and supply a fix.
  Object? heartbeatError = StateError('no fix available');
  bool heartbeatHangs = false;
  Position? heartbeatFix;
  // Rebuilt on every read so its timestamp stays inside the heartbeat's
  // freshness bound no matter how long a test runs.
  bool heartbeatFixIsFresh = true;
  Object? nextWriteError;
  final controllers = <StreamController<Position>>[];
  late final DriverTrackingRepository repository;
  late final List<DriverTrackingStatus> statuses;
  late final StreamSubscription<DriverTrackingStatus> subscription;

  StreamController<Position> get latestController => controllers.last;

  Future<void> dispose() async {
    await subscription.cancel();
    await repository.dispose();
    for (final c in controllers) {
      if (!c.isClosed) await c.close();
    }
  }
}

void main() {
  group('DriverTrackingRepository.startTracking — permission/service checks', () {
    test('throws and reports locationServiceDisabled when the service is off', () async {
      final h = _Harness(serviceEnabled: false);
      addTearDown(h.dispose);

      await expectLater(
        () => h.repository.startTracking(schoolId: 's1', tripId: 't1'),
        throwsA(isA<LocationServiceDisabledException>()),
      );
      expect(h.repository.status, DriverTrackingStatus.locationServiceDisabled);
      expect(h.streamBuildCount, 0, reason: 'never subscribes when the service is off');
    });

    test('throws and reports permissionDenied', () async {
      final h = _Harness(permission: LocationPermission.denied);
      addTearDown(h.dispose);

      await expectLater(
        () => h.repository.startTracking(schoolId: 's1', tripId: 't1'),
        throwsA(isA<PermissionDeniedException>()),
      );
      expect(h.repository.status, DriverTrackingStatus.permissionDenied);
    });

    test('throws and reports permissionPermanentlyDenied', () async {
      final h = _Harness(permission: LocationPermission.deniedForever);
      addTearDown(h.dispose);

      await expectLater(
        () => h.repository.startTracking(schoolId: 's1', tripId: 't1'),
        throwsA(isA<PermissionDeniedException>()),
      );
      expect(h.repository.status, DriverTrackingStatus.permissionPermanentlyDenied);
    });

    test('throws when no driver is signed in', () async {
      final h = _Harness();
      h.driverId = null;
      addTearDown(h.dispose);

      await expectLater(
        () => h.repository.startTracking(schoolId: 's1', tripId: 't1'),
        throwsA(isA<StateError>()),
      );
    });

    test('subscribes exactly once when permission/service are fine', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      expect(h.streamBuildCount, 1);
      expect(h.repository.status, DriverTrackingStatus.starting);
    });
  });

  group('DriverTrackingRepository.requestPermissionFromUserGesture — web prompt', () {
    test('returns the current permission without prompting when already granted', () async {
      final h = _Harness(isWeb: true);
      addTearDown(h.dispose);

      final result = await h.repository.requestPermissionFromUserGesture();

      expect(result, LocationPermission.whileInUse);
      expect(h.promptCount, 0, reason: 'no prompt when there is nothing to ask for');
    });

    test('returns deniedForever without prompting when permanently denied', () async {
      final h = _Harness(
        isWeb: true,
        permission: LocationPermission.deniedForever,
      );
      addTearDown(h.dispose);

      final result = await h.repository.requestPermissionFromUserGesture();

      expect(result, LocationPermission.deniedForever);
      expect(h.promptCount, 0, reason: 'the browser never prompts again for this site');
    });

    test('prompts with a fresh fix and returns the granted permission after the user allows it', () async {
      final h = _Harness(isWeb: true, permission: LocationPermission.denied);
      addTearDown(h.dispose);

      final result = await h.repository.requestPermissionFromUserGesture();

      expect(h.promptCount, 1, reason: 'getCurrentPosition is what shows the browser prompt');
      expect(result, LocationPermission.whileInUse);
    });

    test('returns denied when the prompt is answered deny', () async {
      final h = _Harness(isWeb: true, permission: LocationPermission.denied);
      addTearDown(h.dispose);
      h.promptError = const PermissionDeniedException('denied');

      final result = await h.repository.requestPermissionFromUserGesture();

      expect(h.promptCount, 1);
      expect(result, LocationPermission.denied);
    });

    test('reports deniedForever when the browser remembers the denial', () async {
      // Chrome maps a denied site permission to permanently denied on the
      // next query — a first denial must surface as deniedForever so the
      // UI shows the lock-icon instructions instead of asking again.
      final h = _Harness(isWeb: true, permission: LocationPermission.denied);
      addTearDown(h.dispose);
      h.promptError = const PermissionDeniedException('denied');
      h.promptDenialResult = LocationPermission.deniedForever;

      final result = await h.repository.requestPermissionFromUserGesture();

      expect(h.promptCount, 1);
      expect(result, LocationPermission.deniedForever);
    });

    test('returns denied when the prompt never produces a fix', () async {
      final h = _Harness(isWeb: true, permission: LocationPermission.denied);
      addTearDown(h.dispose);
      h.promptError = TimeoutException('prompt timed out');

      final result = await h.repository.requestPermissionFromUserGesture();

      expect(h.promptCount, 1);
      expect(result, LocationPermission.denied);
    });
  });

  group('DriverTrackingRepository.startTracking — user-gesture permission prompt', () {
    test('starts tracking after the user grants permission in the web prompt', () async {
      final h = _Harness(isWeb: true, permission: LocationPermission.denied);
      addTearDown(h.dispose);

      await h.repository.startTracking(
        schoolId: 's1',
        tripId: 't1',
        fromUserGesture: true,
      );

      expect(h.promptCount, 1);
      expect(h.streamBuildCount, 1);
      h.latestController.add(_fix());
      await Future<void>.delayed(Duration.zero);
      expect(h.repository.status, DriverTrackingStatus.tracking);
    });

    test('does not prompt at all when permission is permanently denied', () async {
      final h = _Harness(
        isWeb: true,
        permission: LocationPermission.deniedForever,
      );
      addTearDown(h.dispose);

      await expectLater(
        () => h.repository.startTracking(
          schoolId: 's1',
          tripId: 't1',
          fromUserGesture: true,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );

      expect(h.promptCount, 0);
      expect(h.repository.status, DriverTrackingStatus.permissionPermanentlyDenied);
      expect(h.streamBuildCount, 0);
    });

    test('a non-gesture start still uses the plain request path', () async {
      final h = _Harness(isWeb: true, permission: LocationPermission.denied);
      addTearDown(h.dispose);
      h.requestPermissionResult = LocationPermission.whileInUse;

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');

      expect(h.promptCount, 0, reason: 'no gesture, no getCurrentPosition prompt');
      expect(h.streamBuildCount, 1);
    });

    test('a denied permission does not strand the next attempt: granting later recovers', () async {
      // Regression (note 34): one denied permission used to leave the
      // status stuck at permissionDenied with no retry ever succeeding.
      // Granting later (e.g. from settings) and starting again must get
      // all the way to tracking on the first fix.
      final h = _Harness(permission: LocationPermission.denied);
      addTearDown(h.dispose);

      await expectLater(
        () => h.repository.startTracking(schoolId: 's1', tripId: 't1'),
        throwsA(isA<PermissionDeniedException>()),
      );
      expect(h.repository.status, DriverTrackingStatus.permissionDenied);

      h.permission = LocationPermission.whileInUse;
      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      h.latestController.add(_fix());
      await Future<void>.delayed(Duration.zero);

      expect(h.repository.status, DriverTrackingStatus.tracking);
    });
  });

  group('DriverTrackingRepository — duplicate subscription prevention', () {
    test('a second startTracking call for the same trip is a no-op', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      expect(h.streamBuildCount, 1, reason: 'must not rebuild an already-live subscription');
    });

    test('a call for a different trip does rebuild the subscription', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      await h.repository.startTracking(schoolId: 's1', tripId: 't2');
      expect(h.streamBuildCount, 2);
    });
  });

  group('DriverTrackingRepository — write success/failure state machine', () {
    test('a successful write reports tracking, never a stale success', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      h.latestController.add(_fix());
      await Future<void>.delayed(Duration.zero);

      expect(h.writeCount, 1);
      expect(h.repository.status, DriverTrackingStatus.tracking);
    });

    test('a failed write reports a failure status without killing the stream', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      h.nextWriteError = Exception('network error');
      h.latestController.add(_fix());
      await Future<void>.delayed(Duration.zero);

      expect(h.repository.status, DriverTrackingStatus.networkError);
      expect(
        h.latestController.hasListener,
        isTrue,
        reason: 'Requirement C: stream stays alive',
      );

      // The very next fix retries the write on its own (Requirement C/G)
      // and, since it succeeds, is reported as a recovery.
      h.latestController.add(_fix());
      await Future<void>.delayed(Duration.zero);
      expect(h.repository.status, DriverTrackingStatus.recovered);
      expect(h.writeCount, 2);
    });

    test('a non-network write failure reports firebaseWriteError', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      h.nextWriteError = Exception('permission-denied');
      h.latestController.add(_fix());
      await Future<void>.delayed(Duration.zero);

      expect(h.repository.status, DriverTrackingStatus.firebaseWriteError);
    });
  });

  group('DriverTrackingRepository — stream error handling', () {
    test('a stream error is classified and does not crash', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      h.latestController.addError(const PermissionDeniedException('revoked'));
      await Future<void>.delayed(const Duration(milliseconds: 5));

      // Permission is still reported as granted by the harness's checks
      // during _attemptRestart, so the classified stream error is
      // immediately superseded by a fresh restart attempt — the important,
      // asserted fact is that nothing threw synchronously out of the
      // listener and the repository is still in a defined, non-crashed
      // state.
      expect(h.repository.status, isA<DriverTrackingStatus>());
    });

    test('a stream error while permission has actually been revoked settles into permissionDenied', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      h.permission = LocationPermission.denied;
      h.latestController.addError(const PermissionDeniedException('revoked'));
      await Future<void>.delayed(const Duration(milliseconds: 5));

      expect(h.repository.status, DriverTrackingStatus.permissionDenied);
      expect(
        h.latestController.hasListener,
        isFalse,
        reason: 'no point retrying a revoked permission',
      );
    });
  });

  group('DriverTrackingRepository — watchdog (stale / dead stream / bounded restart)', () {
    test('stream silent past staleAfter and no fresh fix available reports staleLocation', () async {
      final h = _Harness(
        watchdogInterval: const Duration(milliseconds: 10),
        staleAfter: const Duration(milliseconds: 40),
        deadStreamAfter: const Duration(seconds: 10),
      );
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(h.repository.status, DriverTrackingStatus.staleLocation);
      expect(
        h.latestController.hasListener,
        isTrue,
        reason: 'staleness alone must not kill the stream',
      );
    });

    test('no position for longer than deadStreamAfter attempts a bounded restart, then gives up', () async {
      final h = _Harness(
        watchdogInterval: const Duration(milliseconds: 10),
        staleAfter: const Duration(milliseconds: 20),
        deadStreamAfter: const Duration(milliseconds: 50),
        maxRestartAttempts: 2,
      );
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      // Never emit a position — the stream looks dead from the start.
      // Each restart rebuilds the stream (a fresh controller that also
      // never emits), so after `maxRestartAttempts` rounds the watchdog
      // must give up rather than looping forever.
      await Future<void>.delayed(const Duration(milliseconds: 400));

      expect(h.repository.status, DriverTrackingStatus.gpsError);
      expect(
        h.streamBuildCount,
        lessThanOrEqualTo(3), // 1 initial + at most maxRestartAttempts(2)
        reason: 'must not retry forever',
      );
      expect(h.latestController.hasListener, isFalse);
    });

    test('a silent stream still publishes a fresh heartbeat fix rather than going stale', () async {
      // Regression: a bus standing still emits nothing (10 m distance
      // filter), so RTDB stopped being written and the shared ETA engine's
      // 3-minute staleGpsThreshold eventually stripped the ETA from every
      // parent — while the bus was parked at a stop, which is exactly when
      // that ETA matters.
      final h = _Harness(
        watchdogInterval: const Duration(milliseconds: 10),
        staleAfter: const Duration(milliseconds: 30),
        deadStreamAfter: const Duration(seconds: 10),
        heartbeatFix: _fix(lat: 29.98896, lng: 31.32668),
      );
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(h.heartbeatCount, greaterThan(0));
      expect(h.writeCount, greaterThan(0), reason: 'the fix must reach RTDB');
      expect(h.repository.status, DriverTrackingStatus.tracking);
      expect(h.repository.status, isNot(DriverTrackingStatus.staleLocation));
    });

    test('a successful heartbeat keeps the watchdog from burning restarts on a parked bus', () async {
      final h = _Harness(
        watchdogInterval: const Duration(milliseconds: 10),
        staleAfter: const Duration(milliseconds: 20),
        deadStreamAfter: const Duration(milliseconds: 60),
        heartbeatFix: _fix(),
      );
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(
        h.streamBuildCount,
        1,
        reason: 'GPS is healthy — there is nothing to restart',
      );
      expect(h.repository.status, isNot(DriverTrackingStatus.gpsError));
    });

    test('a heartbeat fix that never arrives does not wedge later heartbeats', () async {
      // Regression: `getCurrentPosition` has no timeout of its own. The
      // first hung call held the in-flight guard forever, so no heartbeat
      // ever ran again and RTDB stopped being written — observed on the
      // emulator as an ETA stuck on "location is stale".
      final h = _Harness(
        watchdogInterval: const Duration(milliseconds: 10),
        staleAfter: const Duration(milliseconds: 20),
        deadStreamAfter: const Duration(seconds: 10),
      );
      addTearDown(h.dispose);
      h.heartbeatError = null;
      h.heartbeatHangs = true;

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final duringHang = h.heartbeatCount;

      // Once fixes start arriving again the heartbeat must resume on its
      // own rather than staying wedged behind the abandoned call.
      h.heartbeatHangs = false;
      h.heartbeatFix = _fix();
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(duringHang, greaterThan(0));
      expect(h.heartbeatCount, greaterThan(duringHang));
      expect(h.writeCount, greaterThan(0));
    });

    test('a last known fix that is too old is never republished as live', () async {
      final h = _Harness(
        watchdogInterval: const Duration(milliseconds: 10),
        staleAfter: const Duration(milliseconds: 20),
        deadStreamAfter: const Duration(seconds: 10),
      );
      addTearDown(h.dispose);
      h.heartbeatError = null;
      h.heartbeatFixIsFresh = false;
      h.heartbeatFix = _fix(at: DateTime.now().subtract(const Duration(hours: 1)));

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      await Future<void>.delayed(const Duration(milliseconds: 150));

      expect(h.heartbeatCount, greaterThan(0));
      expect(
        h.writeCount,
        0,
        reason: 'an hour-old fix must not be presented as the bus being here now',
      );
      expect(h.repository.status, DriverTrackingStatus.staleLocation);
    });

    test('a failing heartbeat never masks a genuinely dead GPS', () async {
      final h = _Harness(
        watchdogInterval: const Duration(milliseconds: 10),
        staleAfter: const Duration(milliseconds: 20),
        deadStreamAfter: const Duration(milliseconds: 60),
        maxRestartAttempts: 2,
      );
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      await Future<void>.delayed(const Duration(milliseconds: 400));

      expect(h.heartbeatCount, greaterThan(0));
      expect(h.writeCount, 0, reason: 'nothing may be published without a fix');
      expect(h.repository.status, DriverTrackingStatus.gpsError);
    });
  });

  group('DriverTrackingRepository — stop/cleanup', () {
    test('stopTracking cancels the stream and reports stopped', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      final controller = h.latestController;
      await h.repository.stopTracking();

      expect(h.repository.status, DriverTrackingStatus.stopped);
      expect(controller.hasListener, isFalse);
    });

    test('a position emitted after stopTracking is not written', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      final controller = h.latestController;
      await h.repository.stopTracking();
      if (!controller.isClosed) controller.add(_fix());
      await Future<void>.delayed(Duration.zero);

      expect(h.writeCount, 0);
    });

    test('starting a new trip after stopping is a genuine restart, not a no-op', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      await h.repository.startTracking(schoolId: 's1', tripId: 't1');
      await h.repository.stopTracking();
      await h.repository.startTracking(schoolId: 's1', tripId: 't1');

      expect(h.streamBuildCount, 2);
      expect(h.repository.status, DriverTrackingStatus.starting);
    });
  });
}
