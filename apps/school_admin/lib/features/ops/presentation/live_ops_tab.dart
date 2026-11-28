import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:intl/intl.dart';
import 'package:school_shared/school_shared.dart';

import '../../../app/analytics.dart';
import '../../common/presentation/domain_labels.dart';
import '../../deviations/data/deviations_repository.dart';
import '../../emergencies/data/emergencies_repository.dart';
import '../../incidents/data/incidents_repository.dart';
import '../../incidents/presentation/incidents_page.dart';
import '../../schools/data/schools_repository.dart';
import '../../students/data/students_repository.dart';
import '../../trips/data/trips_repository.dart';
import '../data/ops_tracking_repository.dart';
import '../domain/trip_path.dart';
import 'bus_marker_icons.dart';
import 'stop_marker_factory.dart';

/// The fleet-operations control centre: every bus on the road on one map,
/// drawn against the expected path each trip is actually being measured
/// against, with per-bus ETA, live route-deviation flags, incident pins
/// and an unmissable emergency banner.
///
/// Layout is desktop-first — the map sits beside a full-height operations
/// rail on a wide viewport, and the rail moves below the map on a narrow
/// one, rather than the rail's content being hidden on small screens.
class LiveOpsTab extends StatefulWidget {
  const LiveOpsTab({super.key, required this.schoolId, this.readOnly = false});

  final String schoolId;

  /// Staff (read-only role) see the identical map and panels with no
  /// resolve action on emergencies.
  final bool readOnly;

  @override
  State<LiveOpsTab> createState() => _LiveOpsTabState();
}

/// One live GPS fix for a trip, straight off RTDB.
class _BusFix {
  const _BusFix({
    required this.position,
    this.heading = 0,
    this.speedMetersPerSecond,
    this.updatedAt,
  });

  final LatLng position;

  /// The driver's real GPS heading in degrees, 0 when unavailable — the bus
  /// bitmap is drawn pointing north precisely so this can turn it.
  final double heading;
  final double? speedMetersPerSecond;
  final DateTime? updatedAt;
}

/// A trip plus the fields the map needs that [SchoolTrip] doesn't model
/// (`stopOrder`, `boardedStudents`, `droppedOffStudents` live on the trip
/// document but aren't part of the shared model, which stays focused on
/// what all four apps need).
class _LiveTrip {
  const _LiveTrip({
    required this.trip,
    required this.stopOrder,
    required this.boardedStudents,
    required this.droppedOffStudents,
  });

  factory _LiveTrip.fromDoc(String id, Map<String, dynamic> data) {
    return _LiveTrip(
      trip: SchoolTrip.fromMap(id, data),
      stopOrder: List<String>.from(data['stopOrder'] as List? ?? const []),
      boardedStudents: List<String>.from(
        data['boardedStudents'] as List? ?? const [],
      ),
      droppedOffStudents: List<String>.from(
        data['droppedOffStudents'] as List? ?? const [],
      ),
    );
  }

  final SchoolTrip trip;
  final List<String> stopOrder;
  final List<String> boardedStudents;
  final List<String> droppedOffStudents;

  bool get isOnRoad =>
      trip.status == TripStatus.active ||
      trip.status == TripStatus.starting ||
      trip.status == TripStatus.paused ||
      trip.status == TripStatus.emergency;
}

class _LiveOpsTabState extends State<LiveOpsTab> {
  static const _fallbackCenter = LatLng(30.0444, 31.2357);

  final Map<String, _BusFix> _fixes = {};
  final Map<String, DeviationRecord> _deviations = {};

  // Created once, not inline in `build()`: every GPS position update from
  // every bus on the road calls `_updateFix`/`_updateDeviation` below,
  // which calls `setState` on THIS widget — the top of the whole ops
  // screen's tree. A stream built fresh inside `build()` is a *new* Stream
  // instance each call, so these three StreamBuilders were tearing down
  // and resubscribing their Firestore listeners on every single GPS tick,
  // which meant the entire screen — map, trip list, everything — flashed
  // back to its loading spinner and rebuilt from scratch continuously
  // while any bus was broadcasting, not just the map's own bus marker.
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _tripsStream =
      TripsRepository().watchTrips(widget.schoolId);
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _studentsStream =
      StudentsRepository().watchStudents(widget.schoolId, limit: 300);
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _schoolStream =
      SchoolsRepository().watchSchool(widget.schoolId);

  GoogleMapController? _mapController;

  // Filters
  String? _routeFilter;
  bool _showCompleted = false;
  String? _focusedTripId;
  bool _legendOpen = true;

  void _updateFix(String tripId, _BusFix? fix) {
    if (!mounted) return;
    setState(() {
      if (fix == null) {
        _fixes.remove(tripId);
      } else {
        _fixes[tripId] = fix;
      }
    });
  }

  void _updateDeviation(String tripId, DeviationRecord? record) {
    if (!mounted) return;
    setState(() {
      // Only genuinely-ongoing episodes are tracked; a `normal` or
      // already-ended record is not a live deviation and must not keep the
      // bus flagged on the map.
      if (record == null || !record.isOngoing) {
        _deviations.remove(tripId);
      } else {
        _deviations[tripId] = record;
      }
    });
  }

  void _onMapCreated(GoogleMapController controller) {
    _mapController = controller;
  }

  /// Fits the camera to every currently-broadcasting bus. The map never
  /// auto-recenters after its initial load (buses drift out of view as a
  /// trip progresses), so this gives the admin an explicit way to snap
  /// back to "see everything".
  void _fitAllBuses() {
    final controller = _mapController;
    if (controller == null || _fixes.isEmpty) return;

    final points = _fixes.values.map((fix) => fix.position).toList();
    _fitPoints(controller, points);
  }

  void _fitPoints(GoogleMapController controller, List<LatLng> points) {
    if (points.isEmpty) return;
    if (points.length == 1) {
      controller.animateCamera(CameraUpdate.newLatLngZoom(points.first, 15));
      return;
    }

    var minLat = points.first.latitude;
    var maxLat = points.first.latitude;
    var minLng = points.first.longitude;
    var maxLng = points.first.longitude;
    for (final point in points) {
      minLat = minLat < point.latitude ? minLat : point.latitude;
      maxLat = maxLat > point.latitude ? maxLat : point.latitude;
      minLng = minLng < point.longitude ? minLng : point.longitude;
      maxLng = maxLng > point.longitude ? maxLng : point.longitude;
    }

    controller.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat, minLng),
          northeast: LatLng(maxLat, maxLng),
        ),
        64,
      ),
    );
  }

  void _focusTrip(String tripId) {
    setState(() => _focusedTripId = _focusedTripId == tripId ? null : tripId);
    final controller = _mapController;
    final fix = _fixes[tripId];
    if (controller != null && fix != null) {
      controller.animateCamera(CameraUpdate.newLatLngZoom(fix.position, 15));
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _tripsStream,
      builder: (context, tripsSnapshot) {
        if (tripsSnapshot.hasError) {
          return ErrorStateView(onRetry: () => setState(() {}));
        }
        if (!tripsSnapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _studentsStream,
          builder: (context, studentsSnapshot) {
            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: _schoolStream,
              builder: (context, schoolSnapshot) {
                final allTrips = (tripsSnapshot.data?.docs ?? const [])
                    .map((doc) => _LiveTrip.fromDoc(doc.id, doc.data()))
                    .toList();

                // Trips whose location must be subscribed to: the ones
                // actually on the road. A completed trip has no live
                // position, so showing it never means subscribing to one.
                final onRoad = allTrips.where((t) => t.isOnRoad).toList();

                final completedToday = allTrips.where((t) {
                  if (t.trip.status != TripStatus.completed) return false;
                  final completedAt = t.trip.completedAt;
                  if (completedAt == null) return false;
                  final now = DateTime.now();
                  return completedAt.year == now.year &&
                      completedAt.month == now.month &&
                      completedAt.day == now.day;
                }).toList();

                // Feature: Upcoming/Ongoing/Previous trip split — a
                // scheduled trip is fetched by `watchTrips` like any other
                // but was previously never surfaced anywhere on this
                // screen at all, leaving "what's coming up today" with no
                // answer short of the admin manually checking each route.
                final upcomingToday =
                    allTrips.where((t) {
                      if (t.trip.status != TripStatus.scheduled) return false;
                      final scheduledAt = t.trip.scheduledAt;
                      final now = DateTime.now();
                      return scheduledAt.year == now.year &&
                          scheduledAt.month == now.month &&
                          scheduledAt.day == now.day;
                    }).toList()..sort(
                      (a, b) =>
                          a.trip.scheduledAt.compareTo(b.trip.scheduledAt),
                    );

                final routeOptions = {
                  for (final trip in [
                    ...onRoad,
                    ...completedToday,
                    ...upcomingToday,
                  ])
                    trip.trip.routeId: trip.trip.routeName.isEmpty
                        ? trip.trip.routeId
                        : trip.trip.routeName,
                };

                bool matchesRoute(_LiveTrip trip) =>
                    _routeFilter == null || trip.trip.routeId == _routeFilter;

                final visibleOnRoad = onRoad.where(matchesRoute).toList();
                // Gates the map's own completed-trip *paths* (a visual
                // declutter toggle) — the rail's own "Previous" section
                // below is a different concern and always lists today's
                // completed trips regardless of this toggle.
                final visibleCompleted = _showCompleted
                    ? completedToday.where(matchesRoute).toList()
                    : <_LiveTrip>[];
                final visibleUpcoming = upcomingToday
                    .where(matchesRoute)
                    .toList();
                final railPrevious = completedToday
                    .where(matchesRoute)
                    .toList();

                final students = <String, Student>{
                  for (final doc in studentsSnapshot.data?.docs ?? const [])
                    doc.id: Student.fromMap(doc.id, doc.data()),
                };
                final schoolData = schoolSnapshot.data?.data();
                final schoolLatitude = (schoolData?['latitude'] as num?)
                    ?.toDouble();
                final schoolLongitude = (schoolData?['longitude'] as num?)
                    ?.toDouble();
                final schoolName = schoolData?['name']?.toString() ?? '';

                // Expected path per visible trip, built exactly the way the
                // server-side deviation engine builds it.
                final paths = <String, List<TripPathStop>>{
                  for (final trip in [...visibleOnRoad, ...visibleCompleted])
                    trip.trip.id: buildTripPath(
                      stopOrder: trip.stopOrder,
                      studentsById: students,
                      boardedStudentIds: trip.boardedStudents,
                      droppedOffStudentIds: trip.droppedOffStudents,
                      schoolLatitude: schoolLatitude,
                      schoolLongitude: schoolLongitude,
                      schoolLabel: schoolName,
                    ),
                };

                final etas = <String, TripEta>{
                  for (final trip in visibleOnRoad)
                    trip.trip.id: computeTripEta(
                      tripStatus: trip.trip.status,
                      stopOrder: toEtaStopPoints(
                        paths[trip.trip.id] ?? const [],
                        direction: trip.trip.direction,
                      ),
                      busLatitude: _fixes[trip.trip.id]?.position.latitude,
                      busLongitude: _fixes[trip.trip.id]?.position.longitude,
                      busSpeedMetersPerSecond:
                          _fixes[trip.trip.id]?.speedMetersPerSecond,
                      busPositionUpdatedAt: _fixes[trip.trip.id]?.updatedAt,
                      routePolyline: trip.trip.routePolyline,
                    ),
                };

                return _LiveOpsScaffold(
                  schoolId: widget.schoolId,
                  readOnly: widget.readOnly,
                  onRoad: onRoad,
                  visibleOnRoad: visibleOnRoad,
                  visibleCompleted: visibleCompleted,
                  visibleUpcoming: visibleUpcoming,
                  railPrevious: railPrevious,
                  paths: paths,
                  etas: etas,
                  fixes: _fixes,
                  deviations: _deviations,
                  routeOptions: routeOptions,
                  routeFilter: _routeFilter,
                  showCompleted: _showCompleted,
                  focusedTripId: _focusedTripId,
                  legendOpen: _legendOpen,
                  onRouteFilterChanged: (value) =>
                      setState(() => _routeFilter = value),
                  onShowCompletedChanged: (value) =>
                      setState(() => _showCompleted = value),
                  onToggleLegend: () =>
                      setState(() => _legendOpen = !_legendOpen),
                  onFocusTrip: _focusTrip,
                  onMapCreated: _onMapCreated,
                  onFitAll: _fixes.isEmpty ? null : _fitAllBuses,
                  fallbackCenter: _fallbackCenter,
                  onPosition: _updateFix,
                  onDeviation: _updateDeviation,
                );
              },
            );
          },
        );
      },
    );
  }
}

/// Everything the map/rail needs, assembled once by the state above.
class _LiveOpsScaffold extends StatelessWidget {
  const _LiveOpsScaffold({
    required this.schoolId,
    required this.readOnly,
    required this.onRoad,
    required this.visibleOnRoad,
    required this.visibleCompleted,
    required this.visibleUpcoming,
    required this.railPrevious,
    required this.paths,
    required this.etas,
    required this.fixes,
    required this.deviations,
    required this.routeOptions,
    required this.routeFilter,
    required this.showCompleted,
    required this.focusedTripId,
    required this.legendOpen,
    required this.onRouteFilterChanged,
    required this.onShowCompletedChanged,
    required this.onToggleLegend,
    required this.onFocusTrip,
    required this.onMapCreated,
    required this.onFitAll,
    required this.fallbackCenter,
    required this.onPosition,
    required this.onDeviation,
  });

  final String schoolId;
  final bool readOnly;
  final List<_LiveTrip> onRoad;
  final List<_LiveTrip> visibleOnRoad;
  final List<_LiveTrip> visibleCompleted;
  final List<_LiveTrip> visibleUpcoming;
  final List<_LiveTrip> railPrevious;
  final Map<String, List<TripPathStop>> paths;
  final Map<String, TripEta> etas;
  final Map<String, _BusFix> fixes;
  final Map<String, DeviationRecord> deviations;
  final Map<String, String> routeOptions;
  final String? routeFilter;
  final bool showCompleted;
  final String? focusedTripId;
  final bool legendOpen;
  final ValueChanged<String?> onRouteFilterChanged;
  final ValueChanged<bool> onShowCompletedChanged;
  final VoidCallback onToggleLegend;
  final ValueChanged<String> onFocusTrip;
  final ValueChanged<GoogleMapController> onMapCreated;
  final VoidCallback? onFitAll;
  final LatLng fallbackCenter;
  final void Function(String tripId, _BusFix? fix) onPosition;
  final void Function(String tripId, DeviationRecord? record) onDeviation;

  @override
  Widget build(BuildContext context) {
    final map = _OpsMap(
      schoolId: schoolId,
      visibleOnRoad: visibleOnRoad,
      visibleCompleted: visibleCompleted,
      paths: paths,
      etas: etas,
      fixes: fixes,
      deviations: deviations,
      focusedTripId: focusedTripId,
      legendOpen: legendOpen,
      routeOptions: routeOptions,
      routeFilter: routeFilter,
      showCompleted: showCompleted,
      onRouteFilterChanged: onRouteFilterChanged,
      onShowCompletedChanged: onShowCompletedChanged,
      onToggleLegend: onToggleLegend,
      onMapCreated: onMapCreated,
      onFitAll: onFitAll,
      fallbackCenter: fallbackCenter,
      broadcasting: fixes.length,
      total: onRoad.length,
    );

    final rail = _OpsRail(
      schoolId: schoolId,
      readOnly: readOnly,
      trips: visibleOnRoad,
      upcoming: visibleUpcoming,
      previous: railPrevious,
      etas: etas,
      fixes: fixes,
      deviations: deviations,
      paths: paths,
      focusedTripId: focusedTripId,
      onFocusTrip: onFocusTrip,
    );

    return Column(
      children: [
        // The emergency banner sits above *everything*, full width, so an
        // admin glancing at the dashboard cannot miss an active SOS even
        // if the map is scrolled or the rail is collapsed.
        _EmergencyTopBanner(schoolId: schoolId),
        Expanded(
          child: Stack(
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth >= 1000) {
                    return Row(
                      children: [
                        Expanded(flex: 3, child: map),
                        SizedBox(width: 380, child: rail),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      Expanded(flex: 3, child: map),
                      Expanded(flex: 2, child: rail),
                    ],
                  );
                },
              ),
              // Invisible: each subscriber feeds one shared marker set, so
              // N independent live streams can drive one map.
              for (final trip in onRoad) ...[
                _TripLocationSubscriber(
                  key: ValueKey('loc-${trip.trip.id}'),
                  schoolId: schoolId,
                  tripId: trip.trip.id,
                  onPosition: (fix) => onPosition(trip.trip.id, fix),
                ),
                _TripDeviationSubscriber(
                  key: ValueKey('dev-${trip.trip.id}'),
                  schoolId: schoolId,
                  tripId: trip.trip.id,
                  onDeviation: (record) => onDeviation(trip.trip.id, record),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Map
// ---------------------------------------------------------------------------

/// Colours for each thing the map draws. Kept as one function so the map
/// and its legend can never disagree about what a colour means.
class _MapPalette {
  const _MapPalette(this.colors);
  final AppColorTokens colors;

  Color get expectedPath => colors.info;
  Color get deviationLink => colors.warning;
  Color get completedPath => colors.textMuted;
  Color get pendingStop => colors.textMuted;
  Color get boardedStop => colors.success;
  Color get droppedStop => colors.info;
  Color get schoolStop => colors.textPrimary;
}

class _OpsMap extends StatefulWidget {
  const _OpsMap({
    required this.schoolId,
    required this.visibleOnRoad,
    required this.visibleCompleted,
    required this.paths,
    required this.etas,
    required this.fixes,
    required this.deviations,
    required this.focusedTripId,
    required this.legendOpen,
    required this.routeOptions,
    required this.routeFilter,
    required this.showCompleted,
    required this.onRouteFilterChanged,
    required this.onShowCompletedChanged,
    required this.onToggleLegend,
    required this.onMapCreated,
    required this.onFitAll,
    required this.fallbackCenter,
    required this.broadcasting,
    required this.total,
  });

  final String schoolId;
  final List<_LiveTrip> visibleOnRoad;
  final List<_LiveTrip> visibleCompleted;
  final Map<String, List<TripPathStop>> paths;
  final Map<String, TripEta> etas;
  final Map<String, _BusFix> fixes;
  final Map<String, DeviationRecord> deviations;
  final String? focusedTripId;
  final bool legendOpen;
  final Map<String, String> routeOptions;
  final String? routeFilter;
  final bool showCompleted;
  final ValueChanged<String?> onRouteFilterChanged;
  final ValueChanged<bool> onShowCompletedChanged;
  final VoidCallback onToggleLegend;
  final ValueChanged<GoogleMapController> onMapCreated;
  final VoidCallback? onFitAll;
  final LatLng fallbackCenter;
  final int broadcasting;
  final int total;

  @override
  State<_OpsMap> createState() => _OpsMapState();
}

class _OpsMapState extends State<_OpsMap> with SingleTickerProviderStateMixin {
  /// Bumped whenever a batch of numbered stop pins finishes rendering, to
  /// force one repaint that picks them up out of the cache.
  int _markerGeneration = 0;

  /// The smoothed, currently-drawn position per trip — chases
  /// [_OpsMap.fixes] a little closer every frame instead of jumping
  /// straight to each new GPS fix, so N buses glide continuously between
  /// the (few-seconds-apart) RTDB updates instead of teleporting. The
  /// parent app's single-bus map gets the same effect from a
  /// `TweenAnimationBuilder` restarting on every new fix; with an unbounded,
  /// changing set of buses here, one repeating ticker nudging every entry
  /// a fixed fraction of the way to its target each frame is the simpler
  /// approach and reads identically smooth.
  final Map<String, LatLng> _displayed = {};
  Ticker? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void dispose() {
    _ticker?.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed) {
    if (!mounted) return;
    var moved = false;
    for (final entry in widget.fixes.entries) {
      final target = entry.value.position;
      final current = _displayed[entry.key];
      if (current == null) {
        _displayed[entry.key] = target;
        moved = true;
        continue;
      }
      final dLat = target.latitude - current.latitude;
      final dLng = target.longitude - current.longitude;
      if (dLat.abs() < 1e-7 && dLng.abs() < 1e-7) continue;
      // Exponential "chase": close a fixed fraction of the remaining gap
      // every frame — continuous motion between fixes, and it naturally
      // re-aims mid-flight if a newer fix arrives before the last one was
      // fully caught up to.
      const factor = 0.12;
      _displayed[entry.key] = LatLng(
        current.latitude + dLat * factor,
        current.longitude + dLng * factor,
      );
      moved = true;
    }
    if (_displayed.length != widget.fixes.length) {
      _displayed.removeWhere((id, _) => !widget.fixes.containsKey(id));
      moved = true;
    }
    if (moved) setState(() {});
  }

  /// Renders any stop pin this frame needed but didn't have cached yet,
  /// then triggers a single repaint. Called from build; the cache check
  /// makes repeat calls cheap and the early return stops it looping.
  Future<void> _prepareMarkers(
    List<TripPathStop> stops,
    Set<String> currentStopIds,
    _MapPalette palette,
    double ratio,
  ) async {
    var rendered = false;
    for (final stop in stops) {
      final color = _stopColor(stop, palette);
      final isCurrent = currentStopIds.contains(stop.stopId);
      if (StopMarkerFactory.cached(
            number: stop.sequence,
            progress: stop.progress,
            color: color,
            devicePixelRatio: ratio,
            isCurrent: isCurrent,
          ) !=
          null) {
        continue;
      }
      await StopMarkerFactory.prepare(
        number: stop.sequence,
        progress: stop.progress,
        color: color,
        devicePixelRatio: ratio,
        isCurrent: isCurrent,
      );
      rendered = true;
    }
    for (final trip in widget.visibleOnRoad) {
      final fix = widget.fixes[trip.trip.id];
      if (fix == null) continue;
      final deviation = widget.deviations[trip.trip.id];
      final isEmergency = trip.trip.status == TripStatus.emergency;
      final color = isEmergency
          ? palette.colors.emergency
          : deviation != null
          ? palette.colors.warning
          : palette.colors.info;
      if (BusMarkerIcons.cached(color: color, devicePixelRatio: ratio) !=
          null) {
        continue;
      }
      await BusMarkerIcons.prepare(color: color, devicePixelRatio: ratio);
      rendered = true;
    }
    if (rendered && mounted) {
      setState(() => _markerGeneration++);
    }
  }

  /// A stop's own progress can only tell "boarded" from "pending" — it
  /// can't say *which* pending stop the bus is heading for right now. That
  /// comes from the trip's own computed ETA, which is exactly what "next
  /// stop, clearly marked" means on this map.
  Set<String> _currentStopIds(List<_LiveTrip> trips) => {
    for (final trip in trips) ?widget.etas[trip.trip.id]?.nextStopId,
  };

  Color _stopColor(TripPathStop stop, _MapPalette palette) =>
      switch (stop.progress) {
        TripStopProgress.school => palette.schoolStop,
        TripStopProgress.boarded => palette.boardedStop,
        TripStopProgress.droppedOff => palette.droppedStop,
        TripStopProgress.pending => palette.pendingStop,
      };

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final palette = _MapPalette(colors);
    final ratio = MediaQuery.of(context).devicePixelRatio;

    final focused = widget.focusedTripId;
    // With no route selected and no trip focused, the fleet view is
    // deliberately just moving buses on a clean map — every trip's stops
    // and expected path drawn at once turns a multi-bus school into
    // unreadable spaghetti. Picking one route (or focusing one trip from
    // the rail) is what earns the detail back.
    final showStopsAndPaths = focused != null || widget.routeFilter != null;
    final pathTrips = showStopsAndPaths
        ? [
            ...widget.visibleOnRoad,
            ...widget.visibleCompleted,
          ].where((trip) => focused == null || trip.trip.id == focused).toList()
        : <_LiveTrip>[];

    final allStops = [
      for (final trip in pathTrips) ...?widget.paths[trip.trip.id],
    ];
    final currentStopIds = _currentStopIds(widget.visibleOnRoad);
    // Fire-and-forget: renders anything missing, then repaints once.
    unawaitedPrepare(
      () => _prepareMarkers(allStops, currentStopIds, palette, ratio),
    );

    final markers = <Marker>{};
    final polylines = <Polyline>{};

    for (final trip in pathTrips) {
      final path = widget.paths[trip.trip.id] ?? const [];
      final isCompleted = trip.trip.status == TripStatus.completed;
      final routePolyline = trip.trip.routePolyline;
      if (isCompleted) {
        // A finished trip is history, not something to navigate by — one
        // muted, dashed line over its whole path is what's useful to
        // review, not a "current leg" (there isn't one).
        final points = routePolyline.length >= 2
            ? [for (final point in routePolyline) LatLng(point.lat, point.lng)]
            : (path.length >= 2
                  ? [
                      for (final stop in path)
                        LatLng(stop.latitude, stop.longitude),
                    ]
                  : const <LatLng>[]);
        if (points.length >= 2) {
          polylines.add(
            Polyline(
              polylineId: PolylineId('path-${trip.trip.id}'),
              points: points,
              color: palette.completedPath.withValues(alpha: 0.55),
              width: 3,
              patterns: [PatternItem.dash(18), PatternItem.gap(12)],
            ),
          );
        }
      } else {
        // A trip still on the road only ever gets the one leg it's
        // actually driving right now — the live fix to whichever stop is
        // current — not the rest of the run past that point. Road-
        // following via currentLegRoute when the real route polyline is
        // in yet, otherwise a straight line between the two real points.
        final liveFix = widget.fixes[trip.trip.id];
        final currentStop = path
            .where((s) => currentStopIds.contains(s.stopId))
            .firstOrNull;
        if (liveFix != null && currentStop != null) {
          final from = (
            lat: liveFix.position.latitude,
            lng: liveFix.position.longitude,
          );
          final to = (lat: currentStop.latitude, lng: currentStop.longitude);
          final legPoints = routePolyline.length >= 2
              ? currentLegRoute(routePolyline, from, to)
              : [from, to];
          polylines.add(
            Polyline(
              polylineId: PolylineId('path-current-leg-${trip.trip.id}'),
              points: [
                for (final point in legPoints) LatLng(point.lat, point.lng),
              ],
              color: palette.expectedPath.withValues(alpha: 0.9),
              width: 5,
              zIndex: 1,
            ),
          );
        }
      }

      for (final stop in path) {
        final isCurrent = currentStopIds.contains(stop.stopId);
        final icon = StopMarkerFactory.cached(
          number: stop.sequence,
          progress: stop.progress,
          color: _stopColor(stop, palette),
          devicePixelRatio: ratio,
          isCurrent: isCurrent,
        );
        markers.add(
          Marker(
            markerId: MarkerId('stop-${trip.trip.id}-${stop.stopId}'),
            position: LatLng(stop.latitude, stop.longitude),
            icon: icon ?? BitmapDescriptor.defaultMarker,
            anchor: const Offset(0.5, 0.5),
            zIndexInt: isCurrent ? 2 : 1,
            infoWindow: InfoWindow(
              title: '${stop.sequence}. ${stop.label}',
              snippet: isCurrent
                  ? '${_stopStateLabel(stop.progress, context)} · '
                        '${const S('Next stop', 'المحطة الجاية', fr: "Prochain arrêt", es: "Próxima parada").of(context)}'
                  : _stopStateLabel(stop.progress, context),
            ),
          ),
        );
      }
    }

    // Bus markers last, so they sit above stop pins.
    for (final trip in widget.visibleOnRoad) {
      final fix = widget.fixes[trip.trip.id];
      if (fix == null) continue;
      final displayedPosition = _displayed[trip.trip.id] ?? fix.position;

      final deviation = widget.deviations[trip.trip.id];
      final isEmergency = trip.trip.status == TripStatus.emergency;
      final eta = widget.etas[trip.trip.id];
      final busColor = isEmergency
          ? palette.colors.emergency
          : deviation != null
          ? palette.colors.warning
          : palette.colors.info;
      final busIcon = BusMarkerIcons.cached(
        color: busColor,
        devicePixelRatio: ratio,
      );

      markers.add(
        Marker(
          markerId: MarkerId('bus-${trip.trip.id}'),
          position: displayedPosition,
          // The driver's own reported GPS heading — the bus bitmap is
          // drawn pointing north precisely so this can turn it.
          rotation: fix.heading,
          flat: true,
          anchor: const Offset(0.5, 0.5),
          zIndexInt: 3,
          icon:
              busIcon ??
              BitmapDescriptor.defaultMarkerWithHue(
                isEmergency
                    ? BitmapDescriptor.hueRed
                    : deviation != null
                    ? BitmapDescriptor.hueOrange
                    : BitmapDescriptor.hueAzure,
              ),
          infoWindow: InfoWindow(
            title: trip.trip.routeName.isEmpty
                ? trip.trip.busName
                : '${trip.trip.routeName} · ${trip.trip.busName}',
            snippet: _busSnippet(context, trip, eta, deviation),
          ),
        ),
      );

      // The "how far off route" connector: a dashed line from the bus to
      // the nearest point on its own expected path.
      if (deviation != null) {
        final path = widget.paths[trip.trip.id] ?? const [];
        final nearest = closestPointOnPath(
          latitude: fix.position.latitude,
          longitude: fix.position.longitude,
          path: path,
        );
        if (nearest != null) {
          polylines.add(
            Polyline(
              polylineId: PolylineId('deviation-${trip.trip.id}'),
              points: [
                fix.position,
                LatLng(nearest.latitude, nearest.longitude),
              ],
              color: palette.deviationLink,
              width: 4,
              patterns: [PatternItem.dash(14), PatternItem.gap(10)],
            ),
          );
        }
      }
    }

    final center = widget.fixes.values.isNotEmpty
        ? widget.fixes.values.first.position
        : widget.fallbackCenter;

    return Stack(
      children: [
        GoogleMap(
          gestureRecognizers: mapGestureRecognizers,
          key: ValueKey('ops-map-$_markerGeneration'),
          onMapCreated: widget.onMapCreated,
          initialCameraPosition: CameraPosition(target: center, zoom: 11),
          markers: markers,
          polylines: polylines,
          zoomControlsEnabled: false,
        ),
        // Incident pins are their own overlay so they keep updating from
        // their own stream without rebuilding the whole map body.
        _OpenIncidentsOverlay(schoolId: widget.schoolId),
        PositionedDirectional(
          start: AppSpacing.md,
          top: AppSpacing.md,
          child: _MapFiltersCard(
            broadcasting: widget.broadcasting,
            total: widget.total,
            routeOptions: widget.routeOptions,
            routeFilter: widget.routeFilter,
            showCompleted: widget.showCompleted,
            onRouteFilterChanged: widget.onRouteFilterChanged,
            onShowCompletedChanged: widget.onShowCompletedChanged,
          ),
        ),
        PositionedDirectional(
          end: AppSpacing.md,
          top: AppSpacing.md,
          child: _RecenterButton(onPressed: widget.onFitAll),
        ),
        PositionedDirectional(
          start: AppSpacing.md,
          bottom: AppSpacing.md,
          child: _MapLegend(
            open: widget.legendOpen,
            onToggle: widget.onToggleLegend,
            palette: palette,
          ),
        ),
      ],
    );
  }

  String _busSnippet(
    BuildContext context,
    _LiveTrip trip,
    TripEta? eta,
    DeviationRecord? deviation,
  ) {
    final parts = <String>[trip.trip.busPlateNumber];

    if (deviation != null) {
      parts.add(
        S(
          'OFF ROUTE by ${deviation.currentDeviationMeters.round()} m',
          'خارج المسار بـ ${deviation.currentDeviationMeters.round()} متر',
          fr: "HORS ITINÉRAIRE de ${deviation.currentDeviationMeters.round()} m",
          es: "FUERA DE RUTA por ${deviation.currentDeviationMeters.round()} m",
        ).of(context),
      );
    }

    final etaLabel = formatEtaMinutes(eta?.etaToNextStop);
    if (etaLabel != null) {
      parts.add(
        S(
          'Next stop $etaLabel',
          'المحطة الجاية $etaLabel',
          fr: "Prochain arrêt $etaLabel",
          es: "Próxima parada $etaLabel",
        ).of(context),
      );
    } else if (eta?.unavailableReason != null) {
      parts.add(_etaUnavailableLabel(eta!.unavailableReason!, context));
    }

    return parts.where((part) => part.isNotEmpty).join(' · ');
  }
}

/// Runs a fire-and-forget async side effect from build without tripping
/// the `discarded_futures`/`unawaited_futures` lints, and without the
/// caller needing to import `dart:async` just for `unawaited`.
void unawaitedPrepare(Future<void> Function() action) {
  action();
}

String _stopStateLabel(TripStopProgress progress, BuildContext context) =>
    switch (progress) {
      TripStopProgress.pending => const S(
        'Not yet reached',
        'لسه موصلش',
        fr: "Pas encore atteint",
        es: "Aún no alcanzado",
      ).of(context),
      TripStopProgress.boarded => const S(
        'Boarded',
        'ركب',
        fr: "Monté",
        es: "Abordado",
      ).of(context),
      TripStopProgress.droppedOff => const S(
        'Dropped off',
        'نزل',
        fr: "Déposé",
        es: "Bajado",
      ).of(context),
      TripStopProgress.school => const S(
        'School',
        'المدرسة',
        fr: "École",
        es: "Escuela",
      ).of(context),
    };

String _etaUnavailableLabel(
  EtaUnavailableReason reason,
  BuildContext context,
) => switch (reason) {
  EtaUnavailableReason.tripNotActive => const S(
    'Trip not moving yet',
    'الرحلة لسه مبدأتش',
    fr: "Trajet pas encore en mouvement",
    es: "El viaje aún no se mueve",
  ).of(context),
  EtaUnavailableReason.noGpsSignal => const S(
    'No GPS signal',
    'مفيش إشارة GPS',
    fr: "Pas de signal GPS",
    es: "Sin señal GPS",
  ).of(context),
  EtaUnavailableReason.staleGps => const S(
    'GPS out of date',
    'إشارة GPS قديمة',
    fr: "GPS obsolète",
    es: "GPS desactualizado",
  ).of(context),
  EtaUnavailableReason.allStopsCompleted => const S(
    'All stops done',
    'كل المحطات خلصت',
    fr: "Tous les arrêts terminés",
    es: "Todas las paradas completadas",
  ).of(context),
  EtaUnavailableReason.noRemainingStops => const S(
    'No stop order set',
    'مفيش ترتيب محطات',
    fr: "Aucun ordre d'arrêts défini",
    es: "Sin orden de paradas definido",
  ).of(context),
};

/// "N of M broadcasting", plus the map's own filters. A genuinely floating
/// surface over the map, so it gets an explicit elevation shadow rather
/// than the flat border-forward treatment ordinary cards use.
class _MapFiltersCard extends StatelessWidget {
  const _MapFiltersCard({
    required this.broadcasting,
    required this.total,
    required this.routeOptions,
    required this.routeFilter,
    required this.showCompleted,
    required this.onRouteFilterChanged,
    required this.onShowCompletedChanged,
  });

  final int broadcasting;
  final int total;
  final Map<String, String> routeOptions;
  final String? routeFilter;
  final bool showCompleted;
  final ValueChanged<String?> onRouteFilterChanged;
  final ValueChanged<bool> onShowCompletedChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final theme = Theme.of(context);

    return Container(
      width: 260,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: AppShadows.level1(colors.textPrimary),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.directions_bus_filled_rounded,
                size: 18,
                color: colors.textSecondary,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  total == 0
                      ? const S(
                          'No trips on the road right now.',
                          'مفيش رحلات على الطريق دلوقتي.',
                          fr: "Aucun trajet en cours actuellement.",
                          es: "No hay viajes en curso en este momento.",
                        ).of(context)
                      : S(
                          '$broadcasting of $total bus(es) broadcasting',
                          '$broadcasting من $total باص بيبث موقعه',
                          fr: "$broadcasting sur $total bus en diffusion",
                          es: "$broadcasting de $total autobús(es) transmitiendo",
                        ).of(context),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          if (routeOptions.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            DropdownButtonFormField<String?>(
              initialValue: routeFilter,
              isDense: true,
              isExpanded: true,
              decoration: InputDecoration(
                isDense: true,
                labelText: const S(
                  'Route',
                  'الخط',
                  fr: "Itinéraire",
                  es: "Ruta",
                ).of(context),
              ),
              items: [
                DropdownMenuItem<String?>(
                  value: null,
                  child: Text(
                    const S(
                      'All routes',
                      'كل الخطوط',
                      fr: "Tous les itinéraires",
                      es: "Todas las rutas",
                    ).of(context),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
                for (final entry in routeOptions.entries)
                  DropdownMenuItem<String?>(
                    value: entry.key,
                    child: Text(
                      entry.value,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
              ],
              onChanged: onRouteFilterChanged,
            ),
          ],
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              Expanded(
                child: Text(
                  const S(
                    "Show today's completed",
                    'إظهار المكتملة النهارده',
                    fr: "Afficher les trajets terminés aujourd'hui",
                    es: "Mostrar los completados hoy",
                  ).of(context),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
              Switch(value: showCompleted, onChanged: onShowCompletedChanged),
            ],
          ),
        ],
      ),
    );
  }
}

/// A floating "fit all buses" control. Disabled (not hidden) when nothing
/// is broadcasting yet, per `design-system/MASTER.md` §9.
class _RecenterButton extends StatelessWidget {
  const _RecenterButton({required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        shape: BoxShape.circle,
        boxShadow: AppShadows.level1(colors.textPrimary),
      ),
      child: IconButton(
        tooltip: const S(
          'Fit all buses',
          'عرض كل الباصات',
          fr: "Afficher tous les bus",
          es: "Ajustar todos los autobuses",
        ).of(context),
        icon: Icon(
          Icons.center_focus_strong_rounded,
          color: onPressed == null ? colors.disabled : colors.textPrimary,
        ),
        onPressed: onPressed,
      ),
    );
  }
}

/// Explains every colour and marker state on the map. Collapsible, because
/// on a small viewport it would otherwise cover the very thing it explains.
class _MapLegend extends StatelessWidget {
  const _MapLegend({
    required this.open,
    required this.onToggle,
    required this.palette,
  });

  final bool open;
  final VoidCallback onToggle;
  final _MapPalette palette;

  @override
  Widget build(BuildContext context) {
    final colors = palette.colors;
    final theme = Theme.of(context);

    if (!open) {
      return Container(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          boxShadow: AppShadows.level1(colors.textPrimary),
        ),
        child: IconButton(
          tooltip: const S(
            'Show legend',
            'إظهار المفتاح',
            fr: "Afficher la légende",
            es: "Mostrar leyenda",
          ).of(context),
          icon: const Icon(Icons.info_outline),
          onPressed: onToggle,
        ),
      );
    }

    Widget row(Color color, String label, {bool ring = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: ring ? Colors.transparent : color,
              border: Border.all(color: color, width: ring ? 3 : 1),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.textSecondary,
            ),
          ),
        ],
      ),
    );

    return Container(
      width: 230,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: AppShadows.level1(colors.textPrimary),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  const S(
                    'Legend',
                    'مفتاح الخريطة',
                    fr: "Légende",
                    es: "Leyenda",
                  ).of(context),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
              InkWell(
                onTap: onToggle,
                child: Icon(Icons.close, size: 16, color: colors.textMuted),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          row(
            colors.info,
            const S(
              'Bus en route',
              'أتوبيس في الطريق',
              fr: "Bus en route",
              es: "Autobús en ruta",
            ).of(context),
          ),
          row(
            colors.warning,
            const S(
              'Bus off route',
              'أتوبيس خارج المسار',
              fr: "Bus hors itinéraire",
              es: "Autobús fuera de ruta",
            ).of(context),
          ),
          row(
            colors.emergency,
            const S(
              'Bus in emergency',
              'أتوبيس في حالة طوارئ',
              fr: "Bus en urgence",
              es: "Autobús en emergencia",
            ).of(context),
          ),
          const Divider(height: AppSpacing.lg),
          row(
            palette.pendingStop,
            const S(
              'Stop pending',
              'محطة لسه',
              fr: "Arrêt en attente",
              es: "Parada pendiente",
            ).of(context),
          ),
          row(
            palette.boardedStop,
            const S(
              'Student boarded',
              'الطالب ركب',
              fr: "Élève monté",
              es: "Estudiante abordó",
            ).of(context),
          ),
          row(
            palette.droppedStop,
            const S(
              'Student dropped off',
              'الطالب نزل',
              fr: "Élève déposé",
              es: "Estudiante bajó",
            ).of(context),
            ring: true,
          ),
          const Divider(height: AppSpacing.lg),
          Text(
            const S(
              'Solid line: expected path. Dashed to a bus: how far it is '
                  'off that path.',
              'الخط المتصل: المسار المتوقع. الخط المتقطع للأتوبيس: بعده عن '
                  'المسار ده.',
              fr:
                  "Ligne continue : trajet prévu. Ligne pointillée vers un "
                  "bus : à quelle distance il est de ce trajet.",
              es:
                  "Línea sólida: ruta esperada. Línea discontinua hacia un "
                  "autobús: qué tan lejos está de esa ruta.",
            ).of(context),
            style: theme.textTheme.bodySmall?.copyWith(color: colors.textMuted),
          ),
        ],
      ),
    );
  }
}

/// A floating counter of open incidents that carry coordinates, opening a
/// sheet that lists them and links each to its own map view.
///
/// Deliberately *not* extra pins in the map's own marker set: incidents
/// are reported at arbitrary points that would collide visually with the
/// numbered stop pins and bus markers this map exists to show. Keeping
/// them one tap away preserves the map's legibility while still surfacing
/// them here rather than only on the Incidents tab.
class _OpenIncidentsOverlay extends StatefulWidget {
  const _OpenIncidentsOverlay({required this.schoolId});

  final String schoolId;

  @override
  State<_OpenIncidentsOverlay> createState() => _OpenIncidentsOverlayState();
}

class _OpenIncidentsOverlayState extends State<_OpenIncidentsOverlay> {
  // Same reasoning as _ActiveEmergenciesPanel: this overlay sits inside the
  // map, which rebuilds on every GPS tick — a stream built fresh in
  // `build()` resubscribed on every one of those, flickering this chip.
  late final Stream<List<SchoolIncident>> _stream = IncidentsRepository()
      .watchOpenIncidents(widget.schoolId);

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<SchoolIncident>>(
      stream: _stream,
      builder: (context, snapshot) {
        final located = (snapshot.data ?? const [])
            .where((incident) => incident.hasLocation)
            .toList();
        if (located.isEmpty) return const SizedBox.shrink();

        return PositionedDirectional(
          end: AppSpacing.md,
          top: 64,
          child: _OpenIncidentsChip(incidents: located),
        );
      },
    );
  }
}

class _OpenIncidentsChip extends StatelessWidget {
  const _OpenIncidentsChip({required this.incidents});

  final List<SchoolIncident> incidents;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.pill),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          builder: (sheetContext) => SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Text(
                    const S(
                      'Open incidents with a location',
                      'بلاغات مفتوحة ليها مكان',
                      fr: "Incidents ouverts avec une localisation",
                      es: "Incidentes abiertos con ubicación",
                    ).of(sheetContext),
                    style: Theme.of(sheetContext).textTheme.titleSmall,
                  ),
                ),
                for (final incident in incidents)
                  ListTile(
                    leading: Icon(
                      incidentTypeIcon(incident.type),
                      color: colors.warning,
                    ),
                    title: Text(incidentTypeLabel(incident.type, sheetContext)),
                    subtitle: Text(
                      DateFormat.yMMMd().add_jm().format(incident.createdAt),
                    ),
                    trailing: const Icon(Icons.map_outlined),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => IncidentMapPage(incident: incident),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(color: colors.warning.withValues(alpha: 0.45)),
            boxShadow: AppShadows.level1(colors.textPrimary),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.report_outlined, size: 16, color: colors.warning),
              const SizedBox(width: AppSpacing.xs),
              Text(
                S(
                  '${incidents.length} open incident(s)',
                  '${incidents.length} بلاغ مفتوح',
                  fr: "${incidents.length} incident(s) ouvert(s)",
                  es: "${incidents.length} incidente(s) abierto(s)",
                ).of(context),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.warning),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Operations rail
// ---------------------------------------------------------------------------

/// The buses / deviations / emergencies rail beside the map.
class _OpsRail extends StatelessWidget {
  const _OpsRail({
    required this.schoolId,
    required this.readOnly,
    required this.trips,
    required this.upcoming,
    required this.previous,
    required this.etas,
    required this.fixes,
    required this.deviations,
    required this.paths,
    required this.focusedTripId,
    required this.onFocusTrip,
  });

  final String schoolId;
  final bool readOnly;
  final List<_LiveTrip> trips;
  // Feature: Upcoming/Ongoing/Previous trip split — today's not-yet-started
  // and already-finished trips, previously computed elsewhere on this
  // screen (for the map's own "show completed" toggle) but never actually
  // listed here, so the rail only ever answered "what's happening right
  // now" and never "what's coming up" or "what already happened today".
  final List<_LiveTrip> upcoming;
  final List<_LiveTrip> previous;
  final Map<String, TripEta> etas;
  final Map<String, _BusFix> fixes;
  final Map<String, DeviationRecord> deviations;
  final Map<String, List<TripPathStop>> paths;
  final String? focusedTripId;
  final ValueChanged<String> onFocusTrip;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return Container(
      decoration: BoxDecoration(
        color: colors.background,
        border: BorderDirectional(start: BorderSide(color: colors.border)),
      ),
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          _ActiveEmergenciesPanel(schoolId: schoolId, readOnly: readOnly),
          _DeviationsPanel(
            trips: trips,
            deviations: deviations,
            onFocusTrip: onFocusTrip,
          ),
          const SizedBox(height: AppSpacing.sm),
          _RailSection(
            title: const S(
              'Upcoming',
              'قادمة',
              fr: "À venir",
              es: "Próximos",
            ).of(context),
            count: upcoming.length,
            emptyLabel: const S(
              'No more trips scheduled today.',
              'مفيش رحلات تانية متجدولة النهاردة.',
              fr: "Plus aucun trajet prévu aujourd'hui.",
              es: "No hay más viajes programados hoy.",
            ).of(context),
            children: [
              for (final trip in upcoming)
                _TripSummaryTile(
                  key: ValueKey('upcoming-${trip.trip.id}'),
                  trip: trip,
                  tone: StatusTone.neutral,
                  timeLabel: S(
                    'Scheduled ${_formatTime(trip.trip.scheduledAt)}',
                    'متجدولة ${_formatTime(trip.trip.scheduledAt)}',
                    fr: "Prévu à ${_formatTime(trip.trip.scheduledAt)}",
                    es: "Programado a las ${_formatTime(trip.trip.scheduledAt)}",
                  ).of(context),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          _RailSection(
            title: const S(
              'Ongoing',
              'جارية',
              fr: "En cours",
              es: "En curso",
            ).of(context),
            count: trips.length,
            emptyLabel: const S(
              'No trips on the road.',
              'مفيش رحلات على الطريق.',
              fr: "Aucun trajet en cours.",
              es: "No hay viajes en curso.",
            ).of(context),
            children: [
              for (final trip in trips)
                _BusRailTile(
                  key: ValueKey('ongoing-${trip.trip.id}'),
                  trip: trip,
                  eta: etas[trip.trip.id],
                  fix: fixes[trip.trip.id],
                  deviation: deviations[trip.trip.id],
                  path: paths[trip.trip.id] ?? const [],
                  focused: focusedTripId == trip.trip.id,
                  onTap: () => onFocusTrip(trip.trip.id),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          _RailSection(
            title: const S(
              'Previous',
              'سابقة',
              fr: "Précédents",
              es: "Anteriores",
            ).of(context),
            count: previous.length,
            emptyLabel: const S(
              'No completed trips to show yet.',
              'مفيش رحلات خلصت نعرضها لسه.',
              fr: "Aucun trajet terminé à afficher pour l'instant.",
              es: "Aún no hay viajes completados para mostrar.",
            ).of(context),
            children: [
              for (final trip in previous)
                _TripSummaryTile(
                  key: ValueKey('previous-${trip.trip.id}'),
                  trip: trip,
                  tone: StatusTone.success,
                  timeLabel: trip.trip.completedAt == null
                      ? null
                      : S(
                          'Completed ${_formatTime(trip.trip.completedAt!)}',
                          'خلصت ${_formatTime(trip.trip.completedAt!)}',
                          fr: "Terminé à ${_formatTime(trip.trip.completedAt!)}",
                          es: "Completado a las ${_formatTime(trip.trip.completedAt!)}",
                        ).of(context),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static String _formatTime(DateTime time) {
    final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
    final minute = time.minute.toString().padLeft(2, '0');
    final period = time.hour < 12 ? 'AM' : 'PM';
    return '$hour:$minute $period';
  }
}

/// One labeled group in the ops rail — a header with a live count and
/// either its rows or a compact empty state, so "no trips right now" never
/// reads like the section itself failed to load.
class _RailSection extends StatelessWidget {
  const _RailSection({
    required this.title,
    required this.count,
    required this.emptyLabel,
    required this.children,
  });

  final String title;
  final int count;
  final String emptyLabel;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
          child: Row(
            children: [
              Text(
                title.toUpperCase(),
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: colors.textSecondary),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: colors.surfaceElevated,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$count',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: colors.textSecondary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        if (children.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: EmptyStateView(
              compact: true,
              icon: Icons.directions_bus_outlined,
              title: emptyLabel,
            ),
          )
        else
          ...children,
      ],
    );
  }
}

/// A non-live trip row for the Upcoming/Previous sections — no GPS fix, no
/// ETA, nothing to animate; just what the trip is and when it happened or
/// will happen, styled consistently with [_BusRailTile] without borrowing
/// any of its live-tracking-specific fields.
class _TripSummaryTile extends StatelessWidget {
  const _TripSummaryTile({
    super.key,
    required this.trip,
    required this.tone,
    required this.timeLabel,
  });

  final _LiveTrip trip;
  final StatusTone tone;
  final String? timeLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final theme = Theme.of(context);
    final accent = toneColor(colors, tone);

    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Icon(Icons.directions_bus_outlined, size: 18, color: accent),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  trip.trip.routeName.isEmpty
                      ? trip.trip.busName
                      : trip.trip.routeName,
                  style: theme.textTheme.titleSmall,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '${trip.trip.busName} · ${trip.trip.driverName}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.textMuted,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                if (timeLabel != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    timeLabel!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BusRailTile extends StatelessWidget {
  const _BusRailTile({
    super.key,
    required this.trip,
    required this.eta,
    required this.fix,
    required this.deviation,
    required this.path,
    required this.focused,
    required this.onTap,
  });

  final _LiveTrip trip;
  final TripEta? eta;
  final _BusFix? fix;
  final DeviationRecord? deviation;
  final List<TripPathStop> path;
  final bool focused;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final theme = Theme.of(context);
    final isEmergency = trip.trip.status == TripStatus.emergency;

    final accent = isEmergency
        ? colors.emergency
        : deviation != null
        ? colors.warning
        : colors.info;

    final nextStop = eta?.nextStopId == null
        ? null
        : path.where((stop) => stop.stopId == eta!.nextStopId).firstOrNull;
    final etaLabel = formatEtaMinutes(eta?.etaToNextStop);

    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: AppSpacing.sm),
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: focused
                ? accent
                : deviation != null || isEmergency
                ? accent.withValues(alpha: 0.45)
                : colors.border,
            width: focused ? 2 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.directions_bus, size: 18, color: accent),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    trip.trip.routeName.isEmpty
                        ? trip.trip.busName
                        : trip.trip.routeName,
                    style: theme.textTheme.titleSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (fix == null)
                  Tooltip(
                    message: const S(
                      'This bus is not broadcasting its location.',
                      'الأتوبيس ده مش بيبث موقعه.',
                      fr: "Ce bus ne diffuse pas sa position.",
                      es: "Este autobús no está transmitiendo su ubicación.",
                    ).of(context),
                    child: Icon(
                      Icons.gps_off,
                      size: 16,
                      color: colors.textMuted,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${trip.trip.busName} · ${trip.trip.busPlateNumber} · '
              '${trip.trip.driverName}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.textMuted,
              ),
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                if (isEmergency)
                  StatusBadge(
                    label: const S(
                      'Emergency',
                      'حالة طوارئ',
                      fr: "Urgence",
                      es: "Emergencia",
                    ).of(context),
                    tone: StatusTone.emergency,
                  ),
                if (deviation != null)
                  StatusBadge(
                    label: S(
                      'Off route ${deviation!.currentDeviationMeters.round()} m',
                      'خارج المسار ${deviation!.currentDeviationMeters.round()} م',
                      fr: "Hors itinéraire de ${deviation!.currentDeviationMeters.round()} m",
                      es: "Fuera de ruta ${deviation!.currentDeviationMeters.round()} m",
                    ).of(context),
                    tone: StatusTone.error,
                  ),
                if (etaLabel != null)
                  StatusBadge(
                    label: nextStop == null
                        ? S(
                            'Next stop $etaLabel',
                            'المحطة الجاية $etaLabel',
                            fr: "Prochain arrêt $etaLabel",
                            es: "Próxima parada $etaLabel",
                          ).of(context)
                        : S(
                            '${nextStop.label} · $etaLabel',
                            '${nextStop.label} · $etaLabel',
                            fr: "${nextStop.label} · $etaLabel",
                            es: "${nextStop.label} · $etaLabel",
                          ).of(context),
                    tone: StatusTone.info,
                  )
                else if (eta?.unavailableReason != null)
                  StatusBadge(
                    label: _etaUnavailableLabel(
                      eta!.unavailableReason!,
                      context,
                    ),
                    tone: StatusTone.neutral,
                  ),
              ],
            ),
            if (eta != null && eta!.stopsRemaining > 0) ...[
              const SizedBox(height: AppSpacing.sm),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: eta!.routeProgressFraction,
                  minHeight: 6,
                  backgroundColor: colors.border,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                S(
                  '${eta!.stopsCompleted} of '
                      '${eta!.stopsCompleted + eta!.stopsRemaining} stops done',
                  '${eta!.stopsCompleted} من '
                      '${eta!.stopsCompleted + eta!.stopsRemaining} محطة خلصت',
                  fr:
                      "${eta!.stopsCompleted} sur "
                      "${eta!.stopsCompleted + eta!.stopsRemaining} arrêts terminés",
                  es:
                      "${eta!.stopsCompleted} de "
                      "${eta!.stopsCompleted + eta!.stopsRemaining} paradas completadas",
                ).of(context),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textMuted,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Buses currently off their expected path — the deviation counterpart to
/// the emergencies panel, sitting directly alongside it.
class _DeviationsPanel extends StatelessWidget {
  const _DeviationsPanel({
    required this.trips,
    required this.deviations,
    required this.onFocusTrip,
  });

  final List<_LiveTrip> trips;
  final Map<String, DeviationRecord> deviations;
  final ValueChanged<String> onFocusTrip;

  @override
  Widget build(BuildContext context) {
    final active = trips
        .where((trip) => deviations.containsKey(trip.trip.id))
        .toList();
    if (active.isEmpty) return const SizedBox.shrink();

    final colors = context.appColors;
    final theme = Theme.of(context);

    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: colors.warning.withValues(alpha: 0.45)),
        boxShadow: AppShadows.level1(colors.textPrimary),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            child: Row(
              children: [
                Icon(Icons.alt_route, size: 18, color: colors.warning),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    S(
                      'Off route (${active.length})',
                      'خارج المسار (${active.length})',
                      fr: "Hors itinéraire (${active.length})",
                      es: "Fuera de ruta (${active.length})",
                    ).of(context),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.warning,
                    ),
                  ),
                ),
              ],
            ),
          ),
          for (final trip in active)
            ListTile(
              dense: true,
              onTap: () => onFocusTrip(trip.trip.id),
              title: Text(
                trip.trip.routeName.isEmpty
                    ? trip.trip.busName
                    : trip.trip.routeName,
                style: theme.textTheme.bodyMedium,
              ),
              subtitle: Text(
                S(
                  '${trip.trip.busName} · '
                      '${deviations[trip.trip.id]!.currentDeviationMeters.round()} m '
                      'off path · since '
                      '${DateFormat.jm().format(deviations[trip.trip.id]!.startedAt)}',
                  '${trip.trip.busName} · '
                      '${deviations[trip.trip.id]!.currentDeviationMeters.round()} م '
                      'عن المسار · من '
                      '${DateFormat.jm().format(deviations[trip.trip.id]!.startedAt)}',
                  fr:
                      "${trip.trip.busName} · "
                      "${deviations[trip.trip.id]!.currentDeviationMeters.round()} m "
                      "hors trajet · depuis "
                      "${DateFormat.jm().format(deviations[trip.trip.id]!.startedAt)}",
                  es:
                      "${trip.trip.busName} · "
                      "${deviations[trip.trip.id]!.currentDeviationMeters.round()} m "
                      "fuera de ruta · desde "
                      "${DateFormat.jm().format(deviations[trip.trip.id]!.startedAt)}",
                ).of(context),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              trailing: Icon(
                Icons.my_location,
                size: 18,
                color: colors.textMuted,
              ),
            ),
          const SizedBox(height: AppSpacing.sm),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Emergencies (Feature: SOS prominence)
// ---------------------------------------------------------------------------

/// A full-width, impossible-to-miss banner shown whenever *any* emergency
/// is active anywhere in the school. This is deliberately additive: it
/// does not change how an emergency is raised or resolved (that logic is
/// untouched in EmergenciesRepository), only how loudly an active one
/// announces itself to an admin glancing at the dashboard.
class _EmergencyTopBanner extends StatefulWidget {
  const _EmergencyTopBanner({required this.schoolId});

  final String schoolId;

  @override
  State<_EmergencyTopBanner> createState() => _EmergencyTopBannerState();
}

class _EmergencyTopBannerState extends State<_EmergencyTopBanner> {
  // Same fix as _ActiveEmergenciesPanel/_OpenIncidentsOverlay: this banner
  // sits at the very top of the ops screen, which rebuilds on every GPS
  // tick — a stream built fresh in `build()` resubscribed every time,
  // flickering the one banner that's supposed to be impossible to miss.
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _stream =
      EmergenciesRepository().watchActiveEmergencies(widget.schoolId);

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snapshot) {
        final docs = snapshot.data?.docs ?? const [];
        if (docs.isEmpty) return const SizedBox.shrink();

        final colors = context.appColors;
        final theme = Theme.of(context);

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          color: colors.emergency,
          child: Row(
            children: [
              const _PulsingDot(color: Colors.white),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  docs.length == 1
                      ? const S(
                          'EMERGENCY IN PROGRESS — a driver has raised an SOS.',
                          'حالة طوارئ جارية — سائق ضغط زر الاستغاثة.',
                          fr:
                              "URGENCE EN COURS — un chauffeur a déclenché "
                              "une alerte SOS.",
                          es:
                              "EMERGENCIA EN CURSO — un conductor ha "
                              "activado una alerta SOS.",
                        ).of(context)
                      : S(
                          '${docs.length} EMERGENCIES IN PROGRESS.',
                          '${docs.length} حالات طوارئ جارية.',
                          fr: "${docs.length} URGENCES EN COURS.",
                          es: "${docs.length} EMERGENCIAS EN CURSO.",
                        ).of(context),
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A slowly pulsing dot. Respects `MediaQuery.disableAnimations` by
/// rendering a static dot instead, per `design-system/MASTER.md` §10/§12 —
/// urgency must never come at the cost of a reduce-motion setting.
class _PulsingDot extends StatefulWidget {
  const _PulsingDot({required this.color});

  final Color color;
  static const size = 12.0;

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dot = Container(
      width: _PulsingDot.size,
      height: _PulsingDot.size,
      decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
    );

    if (MediaQuery.of(context).disableAnimations) return dot;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) => Opacity(
        opacity: 0.35 + _controller.value * 0.65,
        child: Transform.scale(
          scale: 0.85 + _controller.value * 0.35,
          child: child,
        ),
      ),
      child: dot,
    );
  }
}

/// The school's currently-active emergencies with a resolve action.
///
/// Unchanged in what it does — same [EmergenciesRepository] stream, same
/// resolve call — but visually escalated: a pulsing indicator in the
/// header, and it now sits at the very top of the operations rail rather
/// than floating at the bottom of the map where it could be missed.
class _ActiveEmergenciesPanel extends StatefulWidget {
  const _ActiveEmergenciesPanel({
    required this.schoolId,
    this.readOnly = false,
  });

  final String schoolId;
  final bool readOnly;

  @override
  State<_ActiveEmergenciesPanel> createState() =>
      _ActiveEmergenciesPanelState();
}

class _ActiveEmergenciesPanelState extends State<_ActiveEmergenciesPanel> {
  // Created once and held for this widget's lifetime rather than fresh on
  // every build — this panel sits under the ops screen's live GPS tree,
  // which rebuilds on every single position tick from every bus. A stream
  // built inline in `build()` is a *new* Stream instance each time, so
  // StreamBuilder saw its `stream` identity change on every GPS update and
  // tore down/resubscribed its Firestore listener, flashing back to "no
  // data yet" (this panel briefly vanishing) each time — every few seconds,
  // for as long as any bus in the school was broadcasting.
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _stream =
      EmergenciesRepository().watchActiveEmergencies(widget.schoolId);

  @override
  Widget build(BuildContext context) {
    final schoolId = widget.schoolId;
    final readOnly = widget.readOnly;
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snapshot) {
        final docs = snapshot.data?.docs ?? const [];
        if (docs.isEmpty) return const SizedBox.shrink();

        final colors = context.appColors;
        final theme = Theme.of(context);

        return Container(
          margin: const EdgeInsets.only(bottom: AppSpacing.sm),
          decoration: BoxDecoration(
            color: colors.emergency.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: colors.emergency),
            boxShadow: AppShadows.level2(colors.textPrimary),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    _PulsingDot(color: colors.emergency),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        S(
                          'Active emergencies (${docs.length})',
                          'حالات طوارئ نشطة (${docs.length})',
                          fr: "Urgences actives (${docs.length})",
                          es: "Emergencias activas (${docs.length})",
                        ).of(context),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: colors.emergency,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                itemCount: docs.length,
                separatorBuilder: (context, index) =>
                    const Divider(height: AppSpacing.lg),
                itemBuilder: (_, index) {
                  final doc = docs[index];
                  final emergency = SchoolEmergency.fromMap(doc.id, doc.data());
                  return _EmergencyTile(
                    schoolId: schoolId,
                    emergency: emergency,
                    readOnly: readOnly,
                  );
                },
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
          ),
        );
      },
    );
  }
}

class _EmergencyTile extends StatefulWidget {
  const _EmergencyTile({
    required this.schoolId,
    required this.emergency,
    this.readOnly = false,
  });

  final String schoolId;
  final SchoolEmergency emergency;
  final bool readOnly;

  @override
  State<_EmergencyTile> createState() => _EmergencyTileState();
}

class _EmergencyTileState extends State<_EmergencyTile> {
  bool _resolving = false;

  Future<void> _resolve() async {
    setState(() => _resolving = true);
    try {
      await EmergenciesRepository().resolveEmergency(
        schoolId: widget.schoolId,
        tripId: widget.emergency.tripId,
        emergencyId: widget.emergency.id,
      );
      await AppAnalytics.logEmergencyResolved(tripId: widget.emergency.tripId);
      if (!mounted) return;
      AppSnackbar.success(
        context,
        const S(
          'Emergency resolved.',
          'تم حل حالة الطوارئ.',
          fr: "Urgence résolue.",
          es: "Emergencia resuelta.",
        ).of(context),
      );
    } catch (error) {
      if (!mounted) return;
      AppSnackbar.error(context, error.toString());
    } finally {
      if (mounted) setState(() => _resolving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final emergency = widget.emergency;
    final theme = Theme.of(context);
    final colors = context.appColors;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StatusBadge(
                  label: emergencyTypeLabel(emergency.type, context),
                  tone: StatusTone.emergency,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  DateFormat.jm().format(emergency.createdAt),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.textMuted,
                  ),
                ),
                if (emergency.driverNote != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    emergency.driverNote!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (!widget.readOnly) ...[
            const SizedBox(width: AppSpacing.sm),
            AppButton.destructive(
              label: const S(
                'Resolve',
                'حل',
                fr: "Résoudre",
                es: "Resolver",
              ).of(context),
              loading: _resolving,
              onPressed: _resolving ? null : _resolve,
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Live subscribers
// ---------------------------------------------------------------------------

class _TripLocationSubscriber extends StatefulWidget {
  const _TripLocationSubscriber({
    super.key,
    required this.schoolId,
    required this.tripId,
    required this.onPosition,
  });

  final String schoolId;
  final String tripId;
  final ValueChanged<_BusFix?> onPosition;

  @override
  State<_TripLocationSubscriber> createState() =>
      _TripLocationSubscriberState();
}

class _TripLocationSubscriberState extends State<_TripLocationSubscriber> {
  @override
  void dispose() {
    widget.onPosition(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DatabaseEvent>(
      stream: OpsTrackingRepository().watchTripLocation(
        schoolId: widget.schoolId,
        tripId: widget.tripId,
      ),
      builder: (context, snapshot) {
        final raw = snapshot.data?.snapshot.value;
        _BusFix? fix;
        if (raw is Map) {
          final data = Map<Object?, Object?>.from(raw);
          final latitude = (data['latitude'] as num?)?.toDouble();
          final longitude = (data['longitude'] as num?)?.toDouble();
          if (latitude != null && longitude != null) {
            // The driver app writes this node's freshness as `timestamp`
            // (see DriverTrackingRepository) — matches the parent app's own
            // `LiveBusPosition.fromRtdbValue` parsing of the same node.
            final updatedAtMillis = (data['timestamp'] as num?)?.toInt();
            fix = _BusFix(
              position: LatLng(latitude, longitude),
              heading: (data['heading'] as num?)?.toDouble() ?? 0,
              speedMetersPerSecond: (data['speed'] as num?)?.toDouble(),
              updatedAt: updatedAtMillis == null
                  ? null
                  : DateTime.fromMillisecondsSinceEpoch(updatedAtMillis),
            );
          }
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onPosition(fix);
        });
        return const SizedBox.shrink();
      },
    );
  }
}

/// Watches one trip's live `deviation/current` document. Server-written
/// only — see [DeviationsRepository].
class _TripDeviationSubscriber extends StatefulWidget {
  const _TripDeviationSubscriber({
    super.key,
    required this.schoolId,
    required this.tripId,
    required this.onDeviation,
  });

  final String schoolId;
  final String tripId;
  final ValueChanged<DeviationRecord?> onDeviation;

  @override
  State<_TripDeviationSubscriber> createState() =>
      _TripDeviationSubscriberState();
}

class _TripDeviationSubscriberState extends State<_TripDeviationSubscriber> {
  @override
  void dispose() {
    widget.onDeviation(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DeviationRecord?>(
      stream: DeviationsRepository().watchLiveDeviation(
        schoolId: widget.schoolId,
        tripId: widget.tripId,
      ),
      builder: (context, snapshot) {
        final record = snapshot.data;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onDeviation(record);
        });
        return const SizedBox.shrink();
      },
    );
  }
}
