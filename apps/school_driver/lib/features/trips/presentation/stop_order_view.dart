import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:school_shared/school_shared.dart';

import '../../../design/driver_design.dart';
import '../../pickup_verification/presentation/pickup_verification_sheet.dart';
import '../../schools/data/schools_repository.dart';
import '../../students/data/students_repository.dart';
import '../../../widgets/async_error_view.dart';
import '../data/stop_order_repository.dart';
import '../data/trip_location_repository.dart';
import '../domain/live_trip_position.dart';
import '../domain/stop_progress.dart';
import '../domain/trip_completion_guard.dart';
import 'bloc/trips_bloc.dart';
import 'bus_marker_icons.dart';
import 'stop_marker_icons.dart';

/// Today's pickup order for a trip, drawn as a real timeline (a connecting
/// line running through every stop, like a metro line) instead of a plain
/// numbered list — plus a small map of every student's pickup point, and a
/// live "next stop / distance / ETA" header above it.
///
/// This is the driver's own navigation view, so it is deliberately
/// low-interaction: progress (which stop is current, how far it is, when
/// the bus should get there) is *shown*, never something to tap for. The
/// only taps here are the ones that record a real fact — Board, Drop off,
/// a reorder, an absence report, a pickup verification — and each is a
/// single tap on a large target.
class StopOrderView extends StatefulWidget {
  const StopOrderView({
    super.key,
    required this.schoolId,
    required this.tripId,
    required this.routeId,
    required this.tripStatus,
    required this.direction,
    this.routePolyline = const [],
    this.mapHeightFraction = 0.34,
    this.showExpandButton = true,
    this.onAbsenceReported,
    this.readOnly = false,
  });

  final String schoolId;
  final String tripId;
  final String routeId;
  final TripStatus tripStatus;
  final TripDirection direction;
  // Told about a successful driver absence report as it happens, so the
  // trip-completion guard above this widget can treat that student as
  // accounted for. It cannot re-derive this itself by reading Firestore:
  // firestore.rules deliberately lets a driver *write* `attendanceRecords`
  // without being able to read any of it back (see
  // StudentsRepository.reportAbsence), so this in-session notification is
  // the only channel this fact can reach the guard through at all.
  final ValueChanged<String>? onAbsenceReported;
  // The real, road-following path for this trip (Feature: real route
  // lines) — computed server-side (functions/src/index.ts:
  // onTripStopOrderRouted) whenever stopOrder changes. Empty until that's
  // run at least once, in which case this view falls back to a straight
  // line between stops rather than drawing nothing.
  final List<({double lat, double lng})> routePolyline;
  // How much of the screen's height the map takes up. The full-screen map
  // page below reuses this same widget with a much larger fraction rather
  // than duplicating the marker/polyline-building logic.
  final double mapHeightFraction;
  // Hidden on the full-screen page itself — there's no need to "expand"
  // a map that's already expanded.
  final bool showExpandButton;

  /// A finished trip's record (27 November test, note 21): the same map
  /// and timeline, but nothing left to do — no Board/Drop actions, no
  /// reorder handles, no live "next stop" card and no "Drop off all"
  /// button. The row states (Waiting / On board / Dropped off) still read
  /// from the same boarded/dropped sets, so the record can never disagree
  /// with what actually happened.
  final bool readOnly;

  @override
  State<StopOrderView> createState() => _StopOrderViewState();
}

class _StopOrderViewState extends State<StopOrderView> {
  final _stopOrderRepository = StopOrderRepository();
  final _studentsRepository = StudentsRepository();
  bool _recomputing = false;

  // Map quality: this map previously never captured its own controller at
  // all, so there was no way to re-fit it once the driver panned/zoomed
  // away from wherever `initialCameraPosition` happened to land it — the
  // one real gap next to the parent app's live map, which already has a
  // "fit route" control built on exactly this same controller-plus-bounds
  // pattern (see LiveTripMap._frameRoute).
  GoogleMapController? _mapController;

  /// Frames every currently-drawn marker (every visible stop, plus the bus
  /// once it has a fix) — the same bounds-fitting math LiveTripMap and the
  /// admin fleet map already use, reused rather than reinvented here.
  void _fitMarkers(Set<Marker> markers) {
    final controller = _mapController;
    if (controller == null || markers.isEmpty) return;
    final points = markers.map((m) => m.position).toList();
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
        48,
      ),
    );
  }

  Future<void> _retryComputeOrder() async {
    if (_recomputing) return;
    setState(() => _recomputing = true);
    context.read<TripsBloc>().add(
      TripStopOrderRecomputeRequested(
        schoolId: widget.schoolId,
        tripId: widget.tripId,
        routeId: widget.routeId,
        direction: widget.direction,
      ),
    );
    // The order itself arrives via _orderStream once it's written — this
    // just re-enables the button after a beat so a slow network can't be
    // mistaken for the tap not registering.
    await Future.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _recomputing = false);
  }

  // Created once rather than per build: this widget lives inside the trips
  // ListView and rebuilds on every trip snapshot, and re-subscribing four
  // Firestore listeners each time would churn them needlessly. The parent
  // keys this widget by trip id, so the streams and the trip they belong
  // to can never get out of step.
  late final Stream<List<Student>> _studentsStream = _studentsRepository
      .watchStudentsForRoute(
        schoolId: widget.schoolId,
        routeId: widget.routeId,
      );
  late final Stream<List<String>> _orderStream = _stopOrderRepository
      .watchStopOrder(schoolId: widget.schoolId, tripId: widget.tripId);
  late final Stream<Set<String>> _boardedStream = _stopOrderRepository
      .watchBoardedStudents(schoolId: widget.schoolId, tripId: widget.tripId);
  late final Stream<Set<String>> _droppedOffStream = _stopOrderRepository
      .watchDroppedOffStudents(
        schoolId: widget.schoolId,
        tripId: widget.tripId,
      );
  late final Stream<School?> _schoolStream = SchoolsRepository().watchSchool(
    schoolId: widget.schoolId,
  );
  late final Stream<LiveTripPosition?> _positionStream =
      TripLocationRepository().watchTripPosition(
        schoolId: widget.schoolId,
        tripId: widget.tripId,
      );

  /// Students this driver has successfully reported absent during this
  /// session. Held locally rather than read back from Firestore because a
  /// driver-reported absence lands in `absenceLog`, which firestore.rules
  /// makes admin-readable only — see StudentsRepository.reportAbsence. Each
  /// id in here corresponds to a write that actually committed.
  final _absenceReported = <String>{};

  Future<void> _reportAbsence(Student student) async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: const S(
        'Report not at stop',
        'إبلاغ إنه مكانش في المحطة',
        fr: "Signaler une absence à l'arrêt",
        es: 'Reportar que no estaba en la parada',
      ).of(context),
      message: S(
        'Report that ${student.name} was not at their stop today? The '
            "school and the student's parents are both told straight away. "
            "It does not mark the student absent — only a parent or the "
            'school can do that.',
        'تبلّغ إن ${student.name} مكانش في محطته النهاردة؟ المدرسة وولي '
            'الأمر هيتبلغوا على طول. ده مش بيسجّله غايب — ده ولي الأمر أو '
            'المدرسة بس اللي بيقدروا يعملوه.',
        fr:
            "Signaler que ${student.name} n'était pas à son arrêt "
            "aujourd'hui ? L'école et les parents sont prévenus "
            "immédiatement. Cela ne marque pas l'élève comme absent — "
            "seuls un parent ou l'école peuvent le faire.",
        es:
            '¿Reportar que ${student.name} no estuvo en su parada hoy? Se '
            'avisa de inmediato a la escuela y a los padres. Esto no lo '
            'marca como ausente — solo un padre o la escuela pueden '
            'hacerlo.',
      ).of(context),
      confirmLabel: const S(
        'Send report',
        'إبعت البلاغ',
        fr: 'Envoyer le signalement',
        es: 'Enviar reporte',
      ).of(context),
    );
    if (confirmed != true || !mounted) return;

    try {
      await _studentsRepository.reportAbsence(
        schoolId: widget.schoolId,
        studentId: student.id,
        studentName: student.name,
      );
    } catch (error) {
      if (!mounted) return;
      AppSnackbar.error(context, error.toString());
      return;
    }

    if (!mounted) return;
    setState(() => _absenceReported.add(student.id));
    widget.onAbsenceReported?.call(student.id);
    AppSnackbar.success(
      context,
      const S(
        'Reported to the school and the parents.',
        'تم إبلاغ المدرسة وولي الأمر.',
        fr: "Signalé à l'école et aux parents.",
        es: 'Reportado a la escuela y a los padres.',
      ).of(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Student>>(
      stream: _studentsStream,
      builder: (context, studentsSnapshot) {
        if (studentsSnapshot.hasError) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: AsyncErrorView(compact: true),
          );
        }

        final students = {
          for (final student in studentsSnapshot.data ?? const <Student>[])
            student.id: student,
        };

        return StreamBuilder<List<String>>(
          stream: _orderStream,
          builder: (context, orderSnapshot) {
            if (orderSnapshot.hasError) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: AsyncErrorView(compact: true),
              );
            }

            final order = orderSnapshot.data ?? const <String>[];
            if (order.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: EmptyStateView(
                  compact: true,
                  icon: Icons.hourglass_top_rounded,
                  title: const S(
                    "Computing today's pickup order…",
                    'جارٍ حساب ترتيب الالتقاط لهذا اليوم…',
                    fr: "Calcul de l'ordre de ramassage du jour…",
                    es: 'Calculando el orden de recogida de hoy…',
                  ).of(context),
                  message: const S(
                    "Taking longer than expected? This can happen if your "
                        "GPS fix was slow to arrive — tap below to try again.",
                    'مستني أكتر من المتوقع؟ ده ممكن يحصل لو تحديد '
                        'موقعك اتأخر — دوس تحت عشان تجرب تاني.',
                    fr:
                        'Cela prend plus de temps que prévu ? Cela peut '
                        'arriver si votre signal GPS a mis du temps à '
                        'arriver — appuyez ci-dessous pour réessayer.',
                    es:
                        '¿Está tardando más de lo esperado? Esto puede '
                        'pasar si tu señal GPS tardó en llegar — toca '
                        'abajo para volver a intentarlo.',
                  ).of(context),
                  actionLabel: _recomputing
                      ? const S(
                          'Retrying…',
                          'جارٍ إعادة المحاولة…',
                          fr: 'Nouvelle tentative…',
                          es: 'Reintentando…',
                        ).of(context)
                      : const S(
                          'Retry',
                          'إعادة المحاولة',
                          fr: 'Réessayer',
                          es: 'Reintentar',
                        ).of(context),
                  onAction: _recomputing ? null : _retryComputeOrder,
                ),
              );
            }

            return StreamBuilder<Set<String>>(
              stream: _boardedStream,
              builder: (context, boardedSnapshot) {
                if (boardedSnapshot.hasError) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: AsyncErrorView(compact: true),
                  );
                }

                final boarded = boardedSnapshot.data ?? const <String>{};

                return StreamBuilder<Set<String>>(
                  stream: _droppedOffStream,
                  builder: (context, droppedOffSnapshot) {
                    if (droppedOffSnapshot.hasError) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: AsyncErrorView(compact: true),
                      );
                    }

                    return StreamBuilder<School?>(
                      stream: _schoolStream,
                      builder: (context, schoolSnapshot) {
                        return StreamBuilder<LiveTripPosition?>(
                          stream: _positionStream,
                          builder: (context, positionSnapshot) {
                            return _buildContent(
                              context,
                              students: students,
                              order: order,
                              boarded: boarded,
                              droppedOff:
                                  droppedOffSnapshot.data ?? const <String>{},
                              school: schoolSnapshot.data,
                              busPosition: positionSnapshot.data,
                            );
                          },
                        );
                      },
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  /// The longest run of consecutive *completed* stops from the front of
  Widget _buildContent(
    BuildContext context, {
    required Map<String, Student> students,
    required List<String> order,
    required Set<String> boarded,
    required Set<String> droppedOff,
    required School? school,
    required LiveTripPosition? busPosition,
  }) {
    // The single source of truth for "where is this trip up to" — derived
    // from the same two persisted fields the rest of this screen reads, so
    // the highlighted stop can never disagree with the timeline under it.
    final progress = computeStopProgress(
      order: order,
      boardedStudents: boarded,
      droppedOffStudents: droppedOff,
      direction: widget.direction,
      schoolStopId: schoolStopId,
    );
    // A finished trip has no "current" stop: the progress engine still
    // names the first unreached stop (the school, on a completed outbound
    // trip — school is only ever "reached" by the trip finishing), which
    // would paint a "Heading here now" chip and a highlighted marker on a
    // record that is over. Read-only mode clears it at the source, so
    // every consumer below (timeline row, map marker) agrees.
    final currentStopId = widget.readOnly ? null : progress.currentStopId;

    final ratio = MediaQuery.of(context).devicePixelRatio;

    final schoolPoint = school != null && school.hasLocation
        ? LatLng(school.latitude!, school.longitude!)
        : null;

    final markers = <Marker>{};
    for (var i = 0; i < order.length; i++) {
      final id = order[i];
      final isCurrent = currentStopId == id;

      if (id == schoolStopId) {
        if (schoolPoint == null) continue;
        final state = isCurrent
            ? DriverStopMarkerState.current
            : DriverStopMarkerState.school;
        final color = isCurrent
            ? Theme.of(context).colorScheme.primary
            : Theme.of(context).colorScheme.tertiary;
        final icon = DriverStopMarkerIcons.cached(
          number: i + 1,
          state: state,
          color: color,
          devicePixelRatio: ratio,
        );
        markers.add(
          Marker(
            markerId: const MarkerId(schoolStopId),
            position: schoolPoint,
            icon: icon ?? BitmapDescriptor.defaultMarker,
            anchor: const Offset(0.5, 0.5),
            zIndexInt: isCurrent ? 2 : 1,
            infoWindow: InfoWindow(
              title: const S(
                'School',
                'المدرسة',
                fr: 'École',
                es: 'Escuela',
              ).of(context),
            ),
          ),
        );
        continue;
      }

      final student = students[id];
      if (student == null || !student.hasLocation) continue;

      final state = droppedOff.contains(id)
          ? DriverStopMarkerState.droppedOff
          : boarded.contains(id)
          ? DriverStopMarkerState.boarded
          : isCurrent
          ? DriverStopMarkerState.current
          : DriverStopMarkerState.pending;
      final color = state == DriverStopMarkerState.droppedOff
          ? Theme.of(context).colorScheme.tertiary
          : state == DriverStopMarkerState.boarded
          ? Colors.green.shade600
          : Theme.of(context).colorScheme.primary;

      final icon = DriverStopMarkerIcons.cached(
        number: i + 1,
        state: state,
        color: color,
        devicePixelRatio: ratio,
      );
      unawaited(
        DriverStopMarkerIcons.prepare(
          number: i + 1,
          state: state,
          color: color,
          devicePixelRatio: ratio,
        ).then((_) {
          if (mounted) setState(() {});
        }),
      );

      markers.add(
        Marker(
          markerId: MarkerId(id),
          position: LatLng(student.latitude!, student.longitude!),
          icon: icon ?? BitmapDescriptor.defaultMarker,
          anchor: const Offset(0.5, 0.5),
          zIndexInt: isCurrent ? 2 : 1,
          infoWindow: InfoWindow(title: '${i + 1}. ${student.name}'),
        ),
      );
    }

    // Prepare the school marker's icon too (it's rendered above, but the
    // `prepare` call needs to sit somewhere that doesn't skip on `continue`)
    // and the bus icon, both fire-and-forget with a repaint on completion —
    // the same cache-miss-then-repaint pattern the admin fleet map uses.
    if (schoolPoint != null) {
      final schoolIsCurrent = currentStopId == schoolStopId;
      final schoolColor = schoolIsCurrent
          ? Theme.of(context).colorScheme.primary
          : Theme.of(context).colorScheme.tertiary;
      unawaited(
        DriverStopMarkerIcons.prepare(
          number: order.indexOf(schoolStopId) + 1,
          state: schoolIsCurrent
              ? DriverStopMarkerState.current
              : DriverStopMarkerState.school,
          color: schoolColor,
          devicePixelRatio: ratio,
        ).then((_) {
          if (mounted) setState(() {});
        }),
      );
    }

    final busColor = Theme.of(context).colorScheme.primary;
    final busIcon = DriverBusMarkerIcon.cached(
      color: busColor,
      devicePixelRatio: ratio,
    );
    unawaited(
      DriverBusMarkerIcon.prepare(
        color: busColor,
        devicePixelRatio: ratio,
      ).then((_) {
        if (mounted) setState(() {});
      }),
    );

    final busPoint = busPosition == null
        ? null
        : LatLng(busPosition.latitude, busPosition.longitude);

    // Where the timeline says the bus is headed right now — school for a
    // return trip's first leg or an outbound trip's last one, otherwise
    // whichever student's marker above is drawn in the "current" state.
    LatLng? currentStopPoint;
    if (currentStopId == schoolStopId) {
      currentStopPoint = schoolPoint;
    } else {
      final currentStudent = students[currentStopId];
      if (currentStudent != null && currentStudent.hasLocation) {
        currentStopPoint = LatLng(
          currentStudent.latitude!,
          currentStudent.longitude!,
        );
      }
    }

    // Only ever the one leg — the bus's live position to whichever stop
    // it's heading to right now, not the rest of the trip past that point.
    // A driver watching this screen cares about "how do I get to the next
    // stop", not a full itinerary redrawn on every GPS tick; the numbered
    // markers above already carry the full stop order. Road-following via
    // currentLegRoute when the real route polyline is in yet, otherwise a
    // straight line between the two real points — never nothing, and
    // never the old two-tone "current + rest of route" line.
    final polylines = <Polyline>{};
    if (busPoint != null && currentStopPoint != null) {
      final from = (lat: busPoint.latitude, lng: busPoint.longitude);
      final to = (
        lat: currentStopPoint.latitude,
        lng: currentStopPoint.longitude,
      );
      final legPoints = widget.routePolyline.length >= 2
          ? currentLegRoute(widget.routePolyline, from, to)
          : [from, to];
      polylines.add(
        Polyline(
          polylineId: const PolylineId('current-leg'),
          points: [for (final point in legPoints) LatLng(point.lat, point.lng)],
          color: Theme.of(context).colorScheme.primary,
          width: 5,
          zIndex: 1,
        ),
      );
    }

    final studentStops = order.where((id) => id != schoolStopId).toList();
    final boardedCount = studentStops.where(boarded.contains).length;
    final droppedOffCount = studentStops.where(droppedOff.contains).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: AppSpacing.sm),
        SectionHeader(
          title: const S(
            "Today's route",
            'مسار اليوم',
            fr: 'Itinéraire du jour',
            es: 'Ruta de hoy',
          ).of(context),
          trailing: Text(
            droppedOffCount > 0
                ? S(
                    '$boardedCount / ${studentStops.length} picked up · '
                        '$droppedOffCount dropped off',
                    '$boardedCount من ${studentStops.length} تم اصطحابهم · '
                        '$droppedOffCount تم إنزالهم',
                    fr:
                        '$boardedCount / ${studentStops.length} récupérés '
                        '· $droppedOffCount déposés',
                    es:
                        '$boardedCount / ${studentStops.length} recogidos '
                        '· $droppedOffCount entregados',
                  ).of(context)
                : S(
                    '$boardedCount / ${studentStops.length} picked up',
                    '$boardedCount من ${studentStops.length} تم اصطحابهم',
                    fr: '$boardedCount / ${studentStops.length} récupérés',
                    es: '$boardedCount / ${studentStops.length} recogidos',
                  ).of(context),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (markers.isNotEmpty)
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              // A third of the screen's height rather than a flat number —
              // this is the page's main content once a trip is moving, so
              // it should read as the biggest thing on screen on an actual
              // phone, not a strip above a wall of buttons (Feature:
              // driver app reorganization). The full-screen map page below
              // passes a much larger fraction for exactly the same map.
              height:
                  (MediaQuery.sizeOf(context).height * widget.mapHeightFraction)
                      .clamp(240, MediaQuery.sizeOf(context).height),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: busPoint == null
                        ? GoogleMap(
                            gestureRecognizers: mapGestureRecognizers,
                            initialCameraPosition: CameraPosition(
                              target: markers.first.position,
                              zoom: 12,
                            ),
                            markers: markers,
                            polylines: polylines,
                            zoomControlsEnabled: true,
                            myLocationButtonEnabled: false,
                            onMapCreated: (controller) {
                              _mapController = controller;
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted) _fitMarkers(markers);
                              });
                            },
                          )
                        : TweenAnimationBuilder<LatLng>(
                            // A new `end` on every GPS tick makes the marker
                            // glide from wherever it currently sits to the
                            // new fix instead of jumping there — the same
                            // treatment the parent app's live map gives the
                            // bus it shows.
                            tween: _LatLngTween(begin: busPoint, end: busPoint),
                            duration: const Duration(milliseconds: 900),
                            curve: Curves.easeInOut,
                            builder: (context, animatedBus, _) {
                              final mapMarkers = {
                                ...markers,
                                Marker(
                                  markerId: const MarkerId('self-bus'),
                                  position: animatedBus,
                                  rotation: busPosition!.heading,
                                  flat: true,
                                  anchor: const Offset(0.5, 0.5),
                                  zIndexInt: 3,
                                  icon:
                                      busIcon ??
                                      BitmapDescriptor.defaultMarkerWithHue(
                                        BitmapDescriptor.hueAzure,
                                      ),
                                  infoWindow: InfoWindow(
                                    title: const S(
                                      'Your bus',
                                      'أتوبيسك',
                                      fr: 'Votre bus',
                                      es: 'Tu autobús',
                                    ).of(context),
                                  ),
                                ),
                              };
                              return GoogleMap(
                                gestureRecognizers: mapGestureRecognizers,
                                initialCameraPosition: CameraPosition(
                                  target: animatedBus,
                                  zoom: 13,
                                ),
                                markers: mapMarkers,
                                polylines: polylines,
                                zoomControlsEnabled: true,
                                myLocationButtonEnabled: false,
                                // Only fitted once, right when the controller
                                // first attaches (same "framed once, then
                                // left alone" rule LiveTripMap follows) — a
                                // brand-new GoogleMap element is created here
                                // exactly once, the first time a GPS fix
                                // arrives (see the `busPoint == null` branch
                                // above), so this never re-fires on every
                                // subsequent tick.
                                onMapCreated: (controller) {
                                  _mapController = controller;
                                  WidgetsBinding.instance.addPostFrameCallback((
                                    _,
                                  ) {
                                    if (mounted) _fitMarkers(mapMarkers);
                                  });
                                },
                              );
                            },
                          ),
                  ),
                  // Both controls stacked in one corner. "Fit" used to sit
                  // bottom-start, which in Arabic is exactly where Google's
                  // own attribution is drawn — the button covered it, which
                  // the Maps terms do not allow, and on a narrow phone it
                  // also crowded the native zoom controls opposite.
                  PositionedDirectional(
                    top: AppSpacing.sm,
                    end: AppSpacing.sm,
                    child: Column(
                      children: [
                        if (widget.showExpandButton) ...[
                          _MapExpandButton(
                            onTap: () {
                              // The pushed route sits outside this page's own
                              // BlocProvider scope — captured here and
                              // re-provided below, same fix as
                              // TripDetailPage's own push (see its doc
                              // comment) for the same ProviderNotFoundException.
                              final bloc = context.read<TripsBloc>();
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => BlocProvider.value(
                                    value: bloc,
                                    child: _FullScreenMapPage(
                                      schoolId: widget.schoolId,
                                      tripId: widget.tripId,
                                      routeId: widget.routeId,
                                      tripStatus: widget.tripStatus,
                                      direction: widget.direction,
                                      routePolyline: widget.routePolyline,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: AppSpacing.sm),
                        ],
                        _MapFitButton(
                          onTap: () => _fitMarkers({
                            ...markers,
                            if (busPoint != null)
                              Marker(
                                markerId: const MarkerId('self-bus'),
                                position: busPoint,
                              ),
                          }),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: AppSpacing.md),
        if (!widget.readOnly) ...[
          _DropOffAllButton(
            onBoard: studentsStillOnBoard(
              stopOrder: order.where((id) => id != schoolStopId).toList(),
              boardedStudents: boarded,
              droppedOffStudents: droppedOff,
            ),
            students: students,
            tripStatus: widget.tripStatus,
            busy: context
                .select<TripsBloc, Set<String>>((bloc) {
                  final state = bloc.state;
                  return state is TripsLoaded
                      ? state.busyActions
                      : const <String>{};
                })
                .contains(TripActionKeys.dropOffAll),
            onConfirmed: (ids) {
              context.read<TripsBloc>().add(
                TripStudentsDroppedOff(
                  schoolId: widget.schoolId,
                  tripId: widget.tripId,
                  studentIds: ids.toList(),
                ),
              );
            },
          ),
          NextStopEtaCard(
            schoolId: widget.schoolId,
            tripId: widget.tripId,
            tripStatus: widget.tripStatus,
            direction: widget.direction,
            order: order,
            students: students,
            boarded: boarded,
            droppedOff: droppedOff,
            routePolyline: widget.routePolyline,
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        // Outbound trips end at school (the historical, still-common case);
        // a return trip starts there instead — boarding happens at school,
        // and the final stop is each student's own pickup/drop-off point.
        // A pending (not-yet-boarded, not-school) stop can be dragged to a
        // new position via its own handle — replacing the previous
        // per-row "#N" dropdown, which worked but didn't read as a real
        // reorder the way dragging a stop up or down the timeline does.
        // `ReorderableListView` needs its own non-scrolling slice (this
        // whole view already lives inside the trips list) and every child
        // keyed by something stable across reorders — the stop id itself.
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: order.length,
          onReorderItem: (oldIndex, newIndex) {
            // A finished trip's record cannot be reordered — and with no
            // drag handles (below) this is unreachable anyway; the guard
            // is belt and braces, not the mechanism.
            if (widget.readOnly) return;
            if (newIndex == oldIndex) return;
            final updated = [...order];
            final item = updated.removeAt(oldIndex);
            updated.insert(newIndex, item);
            context.read<TripsBloc>().add(
              TripStopOrderChanged(
                schoolId: widget.schoolId,
                tripId: widget.tripId,
                order: updated,
              ),
            );
          },
          itemBuilder: (context, i) {
            final isSchool = order[i] == schoolStopId;
            final isBoarded = boarded.contains(order[i]);
            final isPending = !isSchool && !isBoarded;
            // Which board/drop-off writes are in flight right now
            // (note 4): the row spins the exact button that was tapped
            // instead of sitting unchanged until the Firestore round trip
            // comes back — an unchanged row is what made the first tap
            // look "missed" in the 27 Nov test.
            final busyActions = context.select<TripsBloc, Set<String>>((bloc) {
              final state = bloc.state;
              return state is TripsLoaded
                  ? state.busyActions
                  : const <String>{};
            });
            // In read-only mode nothing here writes: the row gets no
            // callbacks and hides its buttons, so the record can never
            // fire a board/drop-off/verify/absent write by accident.
            final actionsEnabled = !widget.readOnly;
            return _TimelineRow(
              key: ValueKey(order[i]),
              index: i,
              total: order.length,
              isFirst: i == 0,
              isLast: i == order.length - 1,
              schoolIsFirst: order.isNotEmpty && order.first == schoolStopId,
              label: isSchool
                  ? (i == 0
                        ? const S(
                            'School (starting point)',
                            'المدرسة (نقطة البداية)',
                            fr: 'École (point de départ)',
                            es: 'Escuela (punto de partida)',
                          ).of(context)
                        : const S(
                            'School (final stop)',
                            'المدرسة (آخر محطة)',
                            fr: 'École (dernier arrêt)',
                            es: 'Escuela (última parada)',
                          ).of(context))
                  : students[order[i]]?.name ??
                        const S(
                          'Unknown student',
                          'طالب غير معروف',
                          fr: 'Élève inconnu',
                          es: 'Alumno desconocido',
                        ).of(context),
              isSchool: isSchool,
              isBoarded: isBoarded,
              isDroppedOff: droppedOff.contains(order[i]),
              isCurrent: currentStopId == order[i],
              absenceReported: _absenceReported.contains(order[i]),
              isAbsentToday: students[order[i]]?.isAbsentToday ?? false,
              showActions: actionsEnabled,
              dragHandle: isPending && actionsEnabled
                  ? ReorderableDragStartListener(
                      index: i,
                      child: Icon(
                        Icons.drag_indicator_rounded,
                        size: 20,
                        color: context.appColors.textMuted,
                      ),
                    )
                  : null,
              onBoard: actionsEnabled
                  ? () => context.read<TripsBloc>().add(
                      TripStudentBoarded(
                        schoolId: widget.schoolId,
                        tripId: widget.tripId,
                        studentId: order[i],
                      ),
                    )
                  : () {},
              onDropOff: actionsEnabled
                  ? () => context.read<TripsBloc>().add(
                      TripStudentDroppedOff(
                        schoolId: widget.schoolId,
                        tripId: widget.tripId,
                        studentId: order[i],
                      ),
                    )
                  : () {},
              boardBusy: busyActions.contains(TripActionKeys.board(order[i])),
              dropOffBusy: busyActions.contains(
                TripActionKeys.dropOff(order[i]),
              ),
              onVerifyPickup: !actionsEnabled || students[order[i]] == null
                  ? null
                  : () => showPickupVerificationSheet(
                      context,
                      schoolId: widget.schoolId,
                      tripId: widget.tripId,
                      student: students[order[i]]!,
                    ),
              // Hidden for a student a parent (or the school) has already
              // marked absent today — reporting an absence that's already on
              // the student's own record would add a duplicate log entry and
              // tell the school nothing new.
              onMarkAbsent:
                  !actionsEnabled ||
                      students[order[i]] == null ||
                      students[order[i]]!.isAbsentToday
                  ? null
                  : () => _reportAbsence(students[order[i]]!),
            );
          },
        ),
      ],
    );
  }
}

/// Live "next stop, how far, how long" for the driver's own run, computed
/// with the shared [computeTripEta] engine — the same one the parent app's
/// tracking uses, fed from the same RTDB position everyone else sees, so
/// driver and parent are never looking at two different numbers.
///
/// When there's no reliable ETA this says *why* (the engine's own
/// [EtaUnavailableReason]) instead of hiding the row: "no GPS signal yet"
/// and "all stops completed" are very different situations to be in, and a
/// blank space tells the driver neither.
class NextStopEtaCard extends StatefulWidget {
  const NextStopEtaCard({
    super.key,
    required this.schoolId,
    required this.tripId,
    required this.tripStatus,
    required this.direction,
    required this.order,
    required this.students,
    required this.boarded,
    required this.droppedOff,
    this.routePolyline = const [],
  });

  final String schoolId;
  final String tripId;
  final TripStatus tripStatus;
  final TripDirection direction;
  final List<String> order;
  final Map<String, Student> students;
  final Set<String> boarded;
  final Set<String> droppedOff;
  final List<({double lat, double lng})> routePolyline;

  @override
  State<NextStopEtaCard> createState() => _NextStopEtaCardState();
}

class _NextStopEtaCardState extends State<NextStopEtaCard> {
  late final Stream<School?> _schoolStream = SchoolsRepository().watchSchool(
    schoolId: widget.schoolId,
  );
  late final Stream<LiveTripPosition?> _positionStream =
      TripLocationRepository().watchTripPosition(
        schoolId: widget.schoolId,
        tripId: widget.tripId,
      );

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<School?>(
      stream: _schoolStream,
      builder: (context, schoolSnapshot) {
        return StreamBuilder<LiveTripPosition?>(
          stream: _positionStream,
          builder: (context, positionSnapshot) {
            final position = positionSnapshot.data;
            final eta = computeTripEta(
              tripStatus: widget.tripStatus,
              stopOrder: _stopPoints(schoolSnapshot.data),
              busLatitude: position?.latitude,
              busLongitude: position?.longitude,
              busSpeedMetersPerSecond: position?.speedMetersPerSecond,
              busPositionUpdatedAt: position?.updatedAt,
              routePolyline: widget.routePolyline,
            );
            return _EtaPanel(
              eta: eta,
              nextStopLabel: _labelFor(eta.nextStopId, context),
              direction: widget.direction,
            );
          },
        );
      },
    );
  }

  /// Turns the trip's stop order into the engine's point list. Stops with
  /// no usable coordinate (a student whose pickup point an admin hasn't set
  /// yet, or the school itself before its location is configured) are
  /// dropped rather than given a placeholder — the engine would otherwise
  /// measure real distances to a fictional place.
  List<TripStopPoint> _stopPoints(School? school) {
    final points = <TripStopPoint>[];
    // Same asymmetry computeStopProgress accounts for: an outbound trip
    // ends at school (only "reached" once the trip is completed), but a
    // return trip starts there (boarding happens at school, so it's
    // already behind the bus from the first stop onward).
    final schoolIsFirst =
        widget.order.isNotEmpty && widget.order.first == schoolStopId;
    for (final id in widget.order) {
      if (id == schoolStopId) {
        if (school == null || !school.hasLocation) continue;
        points.add(
          TripStopPoint(
            stopId: id,
            latitude: school.latitude!,
            longitude: school.longitude!,
            isCompleted: schoolIsFirst,
            isSchool: true,
          ),
        );
        continue;
      }
      final student = widget.students[id];
      if (student == null || !student.hasLocation) continue;
      // A stop counts as done once the driver has handled it — boarding
      // on an outbound trip, dropping off on a return trip. Boarding
      // alone on a return trip must not mark the stop done: every child
      // boards at the school before the bus moves, and the next stop
      // after that is the first drop-off home, not "every stop is done".
      final handled = widget.direction == TripDirection.returnTrip
          ? widget.droppedOff.contains(id)
          : widget.boarded.contains(id) || widget.droppedOff.contains(id);
      points.add(
        TripStopPoint(
          stopId: id,
          latitude: student.latitude!,
          longitude: student.longitude!,
          isCompleted: handled,
        ),
      );
    }
    return points;
  }

  String? _labelFor(String? stopId, BuildContext context) {
    if (stopId == null) return null;
    if (stopId == schoolStopId) {
      return const S(
        'School',
        'المدرسة',
        fr: 'École',
        es: 'Escuela',
      ).of(context);
    }
    return widget.students[stopId]?.name ??
        const S(
          'Unknown student',
          'طالب غير معروف',
          fr: 'Élève inconnu',
          es: 'Alumno desconocido',
        ).of(context);
  }
}

/// "Where am I going, how far is it, how long will it take" — the three
/// things a driver looks up most often while the bus is moving.
///
/// Previously all three were caption-sized text on one line, which is the
/// wrong weight for the most-glanced element on the screen: the distance
/// and the time are now figures, sized to be read at a glance rather than
/// parsed as a sentence. The numbers themselves are unchanged — same
/// [computeTripEta] output, same [formatEtaDistance]/[formatEtaDuration].
///
/// When there is no ETA the panel still says *why* (the engine's own
/// [EtaUnavailableReason]) rather than showing an empty frame: "no GPS
/// signal yet" and "every stop is done" are very different situations.
class _EtaPanel extends StatelessWidget {
  const _EtaPanel({
    required this.eta,
    required this.nextStopLabel,
    required this.direction,
  });

  final TripEta eta;
  final String? nextStopLabel;
  final TripDirection direction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final available = eta.hasEta;
    final accent = available ? colors.info : colors.textMuted;

    return DriverSurface(
      accent: available ? colors.info : null,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                available
                    ? Icons.navigation_rounded
                    : Icons.location_off_outlined,
                size: 22,
                color: accent,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      const S(
                        'Next stop',
                        'المحطة التالية',
                        fr: 'Prochain arrêt',
                        es: 'Próxima parada',
                      ).of(context),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      nextStopLabel ??
                          const S(
                            'No next stop',
                            'مفيش محطة تالية',
                            fr: 'Aucun prochain arrêt',
                            es: 'Sin próxima parada',
                          ).of(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (available) ...[
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: _EtaFigure(
                    value: formatEtaDistance(
                      eta.distanceToNextStopMeters!,
                      context,
                    ),
                    label: const S(
                      'Away',
                      'المسافة',
                      fr: 'Distance',
                      es: 'Distancia',
                    ).of(context),
                    tone: colors.info,
                  ),
                ),
                Expanded(
                  child: _EtaFigure(
                    value: formatEtaDuration(eta.etaToNextStop!, context),
                    label: const S(
                      'Arriving in',
                      'الوصول خلال',
                      fr: 'Arrivée dans',
                      es: 'Llegada en',
                    ).of(context),
                    tone: colors.textPrimary,
                  ),
                ),
              ],
            ),
          ] else ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              S(
                'ETA unavailable — '
                    '${etaUnavailableLabel(eta.unavailableReason, context)}',
                'الوقت المتوقع غير متاح — '
                    '${etaUnavailableLabel(eta.unavailableReason, context)}',
                fr:
                    "Heure d'arrivée indisponible — "
                    '${etaUnavailableLabel(eta.unavailableReason, context)}',
                es:
                    'Hora de llegada no disponible — '
                    '${etaUnavailableLabel(eta.unavailableReason, context)}',
              ).of(context),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.textSecondary,
              ),
            ),
          ],
          if (available && eta.etaToFinalStop != null) ...[
            const SizedBox(height: AppSpacing.sm),
            DriverPanel(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              child: Row(
                children: [
                  Icon(
                    direction == TripDirection.returnTrip
                        ? Icons.home_outlined
                        : Icons.school_outlined,
                    size: 16,
                    color: colors.textMuted,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      _finalStopText(context),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// The "how long to the end of the run" line. The final stop is the
  /// school on an outbound trip but the last child's home on a return
  /// trip — the wording has to follow the trip, not the widget.
  String _finalStopText(BuildContext context) {
    final duration = formatEtaDuration(eta.etaToFinalStop!, context);
    if (direction == TripDirection.returnTrip) {
      return S(
        'Last stop in $duration · ${eta.stopsRemaining} stops left',
        'آخر محطة خلال $duration · فاضل ${eta.stopsRemaining} محطة',
        fr:
            'Dernier arrêt dans $duration · '
            '${eta.stopsRemaining} arrêts restants',
        es:
            'Última parada en $duration · '
            '${eta.stopsRemaining} paradas restantes',
      ).of(context);
    }
    return S(
      'School in $duration · ${eta.stopsRemaining} stops left',
      'المدرسة خلال $duration · فاضل ${eta.stopsRemaining} محطة',
      fr: 'École dans $duration · ${eta.stopsRemaining} arrêts restants',
      es: 'Escuela en $duration · ${eta.stopsRemaining} paradas restantes',
    ).of(context);
  }
}

/// One navigation figure — the number large, its meaning small underneath.
///
/// Not [DriverMetric], which counts whole things; these are already
/// formatted and localised strings ("1.4 كم", "under a minute").
class _EtaFigure extends StatelessWidget {
  const _EtaFigure({
    required this.value,
    required this.label,
    required this.tone,
  });

  final String value;
  final String label;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleLarge?.copyWith(
            color: tone,
            fontWeight: FontWeight.w800,
            height: 1.1,
          ),
        ),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(color: colors.textMuted),
        ),
      ],
    );
  }
}

/// Names the engine's own reason rather than collapsing every case into
/// "unavailable" — see [EtaUnavailableReason].
String etaUnavailableLabel(EtaUnavailableReason? reason, BuildContext context) {
  return switch (reason) {
    EtaUnavailableReason.tripNotActive => const S(
      'the trip is not running',
      'الرحلة مش شغالة',
      fr: "le trajet n'est pas en cours",
      es: 'el viaje no está en curso',
    ).of(context),
    EtaUnavailableReason.noGpsSignal => const S(
      'no GPS signal yet',
      'لسه مفيش إشارة GPS',
      fr: 'pas encore de signal GPS',
      es: 'aún sin señal GPS',
    ).of(context),
    EtaUnavailableReason.staleGps => const S(
      'the last GPS fix is out of date',
      'آخر تحديث للموقع قديم',
      fr: 'le dernier signal GPS est obsolète',
      es: 'la última señal GPS está desactualizada',
    ).of(context),
    EtaUnavailableReason.allStopsCompleted => const S(
      'every stop is done',
      'كل المحطات خلصت',
      fr: 'tous les arrêts sont terminés',
      es: 'todas las paradas están completas',
    ).of(context),
    EtaUnavailableReason.noRemainingStops => const S(
      'no stop on this trip has a location set',
      'مفيش محطة في الرحلة دي متسجّل ليها موقع',
      fr: "aucun arrêt de ce trajet n'a de position définie",
      es: 'ninguna parada de este viaje tiene ubicación definida',
    ).of(context),
    null => const S(
      'reason unknown',
      'السبب غير معروف',
      fr: 'raison inconnue',
      es: 'razón desconocida',
    ).of(context),
  };
}

String formatEtaDistance(double meters, BuildContext context) {
  if (meters < 1000) {
    return S(
      '${meters.round()} m',
      '${meters.round()} م',
      fr: '${meters.round()} m',
      es: '${meters.round()} m',
    ).of(context);
  }
  return S(
    '${(meters / 1000).toStringAsFixed(1)} km',
    '${(meters / 1000).toStringAsFixed(1)} كم',
    fr: '${(meters / 1000).toStringAsFixed(1)} km',
    es: '${(meters / 1000).toStringAsFixed(1)} km',
  ).of(context);
}

String formatEtaDuration(Duration duration, BuildContext context) {
  final minutes = duration.inMinutes;
  if (minutes < 1) {
    return const S(
      'under a minute',
      'أقل من دقيقة',
      fr: "moins d'une minute",
      es: 'menos de un minuto',
    ).of(context);
  }
  if (minutes < 60) {
    return S(
      '$minutes min',
      '$minutes دقيقة',
      fr: '$minutes min',
      es: '$minutes min',
    ).of(context);
  }
  final hours = duration.inHours;
  final remainder = minutes - hours * 60;
  if (remainder == 0) {
    return S(
      '$hours h',
      '$hours ساعة',
      fr: '$hours h',
      es: '$hours h',
    ).of(context);
  }
  return S(
    '$hours h $remainder min',
    '$hours ساعة $remainder دقيقة',
    fr: '$hours h $remainder min',
    es: '$hours h $remainder min',
  ).of(context);
}

/// One stop rendered as a segment of a vertical timeline: a dot on a
/// continuous line, the line continuing above/below to connect to
/// neighboring stops, and the stop's details in a card beside it.
///
/// A student passes through three distinct visual states, each with its own
/// colour *and* its own worded pill so they're never told apart by position
/// or hue alone: pending, aboard the bus, and handed over at the end of the
/// ride. The stop the bus is actually heading for is accented again — a
/// coloured card edge and a "heading here now" line, not a fourth badge, so
/// it reads at a glance without competing with the three ridership states.
///
/// The row that records a fact is deliberately the heaviest thing on the
/// screen. Boarding and dropping off used to sit on a ~32dp tonal chip
/// squeezed beside a menu, which is the wrong size for the one control in
/// this app a driver presses while standing at an open bus door with a
/// child waiting: it is now a full-width [DriverSizes.tapTarget] button in
/// the state's own colour. Nothing about *what* it records changed — the
/// same [onBoard]/[onDropOff] callbacks run the same guarded transaction.
class _TimelineRow extends StatelessWidget {
  const _TimelineRow({
    super.key,
    required this.index,
    required this.total,
    required this.isFirst,
    required this.isLast,
    required this.schoolIsFirst,
    required this.label,
    required this.isSchool,
    required this.isBoarded,
    required this.isDroppedOff,
    required this.isCurrent,
    required this.absenceReported,
    required this.isAbsentToday,
    required this.dragHandle,
    required this.onBoard,
    required this.onDropOff,
    required this.onVerifyPickup,
    required this.onMarkAbsent,
    this.boardBusy = false,
    this.dropOffBusy = false,
    // A finished trip's record: the state pills stay (they are the record),
    // but nothing here writes anything — no Board/Drop-off, no verify, no
    // mark-absent, no drag handle. The parent enforces it by passing no
    // callbacks at all (below); this flag only hides the buttons.
    this.showActions = true,
  });

  final int index;
  final int total;
  final bool isFirst;
  final bool isLast;
  final bool schoolIsFirst;
  final String label;
  final bool isSchool;
  final bool isBoarded;
  final bool isDroppedOff;
  final bool isCurrent;
  final bool absenceReported;
  final bool isAbsentToday;
  // A drag handle for reordering — only ever non-null for a pending
  // (not-yet-boarded, not-school) stop, matching who could reorder via the
  // dropdown this replaced. `null` for every other row, which simply
  // renders with nothing to grab.
  final Widget? dragHandle;
  final VoidCallback onBoard;
  final VoidCallback onDropOff;
  final VoidCallback? onVerifyPickup;
  final VoidCallback? onMarkAbsent;
  final bool showActions;
  // The board/drop-off write for this student is in flight — the button
  // spins and takes no second tap instead of sitting unchanged until the
  // Firestore round trip comes back (note 4).
  final bool boardBusy;
  final bool dropOffBusy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final appColors = context.appColors;
    final dotColor = isDroppedOff
        ? appColors.info
        : isBoarded
        ? appColors.success
        : (isSchool ? colors.tertiary : colors.primary);
    final lineColor = colors.outlineVariant.withValues(alpha: 0.7);
    final isDone = isBoarded || isDroppedOff;

    // Accented only where there is something to do or somewhere to go: the
    // stop being driven to, and anyone still aboard who has to be handed
    // over. A finished stop stays a plain card so the eye skips it.
    final accent = isCurrent
        ? colors.primary
        : (!isSchool && isBoarded && !isDroppedOff ? appColors.success : null);

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 28,
            child: Column(
              children: [
                SizedBox(
                  height: 14,
                  child: isFirst
                      ? null
                      : VerticalDivider(
                          width: 2,
                          thickness: 2,
                          color: lineColor,
                        ),
                ),
                Container(
                  width: isSchool ? 24 : 20,
                  height: isSchool ? 24 : 20,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isDone ? dotColor : colors.surface,
                    border: Border.all(color: dotColor, width: 2.5),
                  ),
                  alignment: Alignment.center,
                  child: isDroppedOff
                      ? const Icon(
                          Icons.home_rounded,
                          size: 12,
                          color: Colors.white,
                        )
                      : isBoarded
                      ? const Icon(Icons.check, size: 13, color: Colors.white)
                      : isSchool
                      ? Icon(Icons.flag, size: 13, color: dotColor)
                      : Text(
                          '${index + 1}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: dotColor,
                          ),
                        ),
                ),
                if (!isLast)
                  Expanded(
                    child: VerticalDivider(
                      width: 2,
                      thickness: 2,
                      color: lineColor,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: DriverSurface(
              accent: accent,
              margin: const EdgeInsets.only(bottom: AppSpacing.md),
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (isCurrent) ...[
                    Row(
                      children: [
                        Icon(
                          Icons.my_location_rounded,
                          size: 14,
                          color: colors.primary,
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Flexible(
                          child: Text(
                            const S(
                              'Heading here now',
                              'متجه هنا دلوقتي',
                              fr: 'En route vers ce point',
                              es: 'En camino aquí',
                            ).of(context),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.2,
                              color: colors.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                  ],
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: isSchool
                                ? FontWeight.w800
                                : FontWeight.w700,
                            color: isDroppedOff
                                ? appColors.textSecondary
                                : appColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      if (!isSchool)
                        DriverStatusPill(
                          label: _ridershipLabel(context),
                          tone: _ridershipTone,
                          icon: _ridershipIcon,
                        ),
                    ],
                  ),
                  // Aboard and still to hand over: one action, sized for a
                  // driver standing at the door.
                  if (showActions &&
                      !isSchool &&
                      isBoarded &&
                      !isDroppedOff) ...[
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      children: [
                        _RowMenu(onVerifyPickup: onVerifyPickup),
                        if (onVerifyPickup != null)
                          const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: _RowAction(
                            label: const S(
                              'Drop off',
                              'إنزال',
                              fr: 'Déposer',
                              es: 'Bajar',
                            ).of(context),
                            icon: Icons.how_to_reg_rounded,
                            tone: appColors.info,
                            loading: dropOffBusy,
                            onPressed: dropOffBusy ? null : onDropOff,
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (showActions && !isSchool && !isBoarded) ...[
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      children: [
                        if (dragHandle != null) ...[
                          dragHandle!,
                          const SizedBox(width: AppSpacing.xs),
                        ],
                        _RowMenu(
                          onVerifyPickup: onVerifyPickup,
                          onMarkAbsent: absenceReported ? null : onMarkAbsent,
                        ),
                        if (onVerifyPickup != null ||
                            (onMarkAbsent != null && !absenceReported))
                          const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: _RowAction(
                            label: const S(
                              'Board',
                              'ركوب',
                              fr: 'Monter',
                              es: 'Subir',
                            ).of(context),
                            icon: Icons.person_add_alt_1_rounded,
                            tone: appColors.success,
                            loading: boardBusy,
                            onPressed: boardBusy ? null : onBoard,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// "Absent" is the student's own record (set by a parent or the school);
  /// "Not at stop" is this driver's report of one, which deliberately does
  /// not change that record — see StudentsRepository.reportAbsence.
  String _ridershipLabel(BuildContext context) {
    if (isDroppedOff) {
      return const S(
        'Dropped off',
        'تم الإنزال',
        fr: 'Déposé',
        es: 'Bajó',
      ).of(context);
    }
    if (isBoarded) {
      return const S(
        'On board',
        'على الأتوبيس',
        fr: 'À bord',
        es: 'A bordo',
      ).of(context);
    }
    if (isAbsentToday) {
      return const S('Absent', 'غائب', fr: 'Absent', es: 'Ausente').of(context);
    }
    if (absenceReported) {
      return const S(
        'Not at stop',
        'مكانش في المحطة',
        fr: "Absent à l'arrêt",
        es: 'No estaba',
      ).of(context);
    }
    return const S(
      'Waiting',
      'في الانتظار',
      fr: 'En attente',
      es: 'Pendiente',
    ).of(context);
  }

  StatusTone get _ridershipTone {
    if (isDroppedOff) return StatusTone.info;
    if (isBoarded) return StatusTone.success;
    if (isAbsentToday || absenceReported) return StatusTone.neutral;
    return StatusTone.warning;
  }

  /// A glyph per ridership state, so the three are told apart without
  /// relying on the pill's colour.
  IconData get _ridershipIcon {
    if (isDroppedOff) return Icons.home_rounded;
    if (isBoarded) return Icons.event_seat_rounded;
    if (isAbsentToday) return Icons.person_off_rounded;
    if (absenceReported) return Icons.help_outline_rounded;
    return Icons.schedule_rounded;
  }
}

/// The one thing a row exists to record. Full width, [DriverSizes.tapTarget]
/// tall and filled in the state's colour, because a mis-tap here writes a
/// child's ridership to Firestore and a missed tap leaves them unaccounted
/// for.
class _RowAction extends StatelessWidget {
  const _RowAction({
    required this.label,
    required this.icon,
    required this.tone,
    required this.onPressed,
    this.loading = false,
  });

  final String label;
  final IconData icon;
  final Color tone;
  final VoidCallback? onPressed;
  // The write for this row is in flight — show a spinner in place of
  // the label and take no second tap (note 4).
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foreground = driverForegroundOn(tone);

    return SizedBox(
      height: DriverSizes.tapTarget,
      child: FilledButton(
        onPressed: loading ? null : onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: tone,
          foregroundColor: foreground,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ),
        child: loading
            ? SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: foreground,
                ),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 22),
                  const SizedBox(width: AppSpacing.sm),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: foreground,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// The two per-student actions that aren't part of the main flow, folded
/// behind one small menu rather than adding two more buttons to a row a
/// driver reads at a glance. Entries are omitted entirely when they don't
/// apply, so the menu never shows something that would do nothing.
class _RowMenu extends StatelessWidget {
  const _RowMenu({this.onVerifyPickup, this.onMarkAbsent});

  final VoidCallback? onVerifyPickup;
  final VoidCallback? onMarkAbsent;

  @override
  Widget build(BuildContext context) {
    if (onVerifyPickup == null && onMarkAbsent == null) {
      return const SizedBox.shrink();
    }

    return PopupMenuButton<VoidCallback>(
      tooltip: const S(
        'More actions',
        'إجراءات إضافية',
        fr: "Plus d'actions",
        es: 'Más acciones',
      ).of(context),
      // Sized to the same tap floor as everything else in the row rather
      // than the 20dp icon it used to be.
      constraints: const BoxConstraints(minWidth: 220),
      iconSize: 24,
      padding: const EdgeInsets.all(AppSpacing.sm),
      icon: const Icon(Icons.more_vert),
      onSelected: (action) => action(),
      itemBuilder: (context) => [
        if (onVerifyPickup != null)
          PopupMenuItem(
            value: onVerifyPickup,
            child: Row(
              children: [
                const Icon(Icons.verified_user_outlined, size: 18),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  const S(
                    'Verify pickup',
                    'التحقق من الاستلام',
                    fr: 'Vérifier la prise en charge',
                    es: 'Verificar recogida',
                  ).of(context),
                ),
              ],
            ),
          ),
        if (onMarkAbsent != null)
          PopupMenuItem(
            value: onMarkAbsent,
            child: Row(
              children: [
                const Icon(Icons.person_off_outlined, size: 18),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  const S(
                    'Report not at stop',
                    'مكانش في المحطة',
                    fr: "Signaler absent à l'arrêt",
                    es: 'No estaba en la parada',
                  ).of(context),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Interpolates between two coordinates in a straight line — the same
/// minimal `Tween<LatLng>` the parent app's own live map uses to animate
/// its bus marker.
class _LatLngTween extends Tween<LatLng> {
  _LatLngTween({required LatLng super.begin, required LatLng super.end});

  @override
  LatLng lerp(double t) {
    final b = begin!;
    final e = end!;
    return LatLng(
      b.latitude + (e.latitude - b.latitude) * t,
      b.longitude + (e.longitude - b.longitude) * t,
    );
  }
}

/// Map quality: recenters/fits the camera to every stop (and the bus, once
/// it has a fix) — the one explicit "snap back to see everything" control
/// this map previously had no equivalent of at all, unlike the parent
/// app's live map (LiveTripMap's own fit-route button) and the admin
/// fleet map (_fitAllBuses), both built on the same bounds-fitting idea.
/// Styled to match [_MapExpandButton] since they share the same map corner.
class _MapFitButton extends StatelessWidget {
  const _MapFitButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _MapControl(
      icon: Icons.zoom_out_map_rounded,
      label: const S(
        'Fit the whole route',
        'اعرض المسار كله',
        fr: "Afficher tout l'itinéraire",
        es: 'Mostrar toda la ruta',
      ).of(context),
      onTap: onTap,
    );
  }
}

/// The small "open bigger" affordance overlaid on the compact map — a
/// clipped `SizedBox` inside a scrolling page previously had no way to pan
/// or zoom past the fold, so a driver squinting at a cluster of stops had
/// no way to actually see them (Feature: driver map expand).
class _MapExpandButton extends StatelessWidget {
  const _MapExpandButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _MapControl(
      icon: Icons.fullscreen_rounded,
      label: const S(
        'Open the map full screen',
        'افتح الخريطة على الشاشة كلها',
        fr: "Ouvrir la carte en plein écran",
        es: 'Abrir el mapa a pantalla completa',
      ).of(context),
      onTap: onTap,
    );
  }
}

/// The shared look for the two controls overlaid on the map.
///
/// White on a shadow rather than a translucent black circle: the map
/// underneath is mostly pale, so a dark disc read as a hole punched in it,
/// and the two buttons matched nothing else in the app while sitting
/// directly opposite Google's own white zoom controls. Sized to the app's
/// tap floor — the old ones were 38dp, which is under it.
class _MapControl extends StatelessWidget {
  const _MapControl({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: colors.surface,
        elevation: 2,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(icon, color: colors.textPrimary, size: 24),
          ),
        ),
      ),
    );
  }
}

/// The same live map and stop timeline, just given nearly the whole
/// screen — reached by tapping [_MapExpandButton]. Reuses [StopOrderView]
/// itself rather than re-deriving markers/polylines here, so this can
/// never drift out of sync with the compact map's own logic.
class _FullScreenMapPage extends StatelessWidget {
  const _FullScreenMapPage({
    required this.schoolId,
    required this.tripId,
    required this.routeId,
    required this.tripStatus,
    required this.direction,
    required this.routePolyline,
  });

  final String schoolId;
  final String tripId;
  final String routeId;
  final TripStatus tripStatus;
  final TripDirection direction;
  final List<({double lat, double lng})> routePolyline;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          const S(
            "Today's route",
            'مسار اليوم',
            fr: 'Itinéraire du jour',
            es: 'Ruta de hoy',
          ).of(context),
        ),
      ),
      body: SingleChildScrollView(
        // No docked bottom bar on this page (unlike the trip detail page
        // this map is reached from) to already clear the gesture-nav
        // inset — the report-a-problem buttons at the end of this list
        // otherwise end flush with it.
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg + MediaQuery.viewPaddingOf(context).bottom,
        ),
        child: StopOrderView(
          key: ValueKey('stops-fullscreen-$tripId'),
          schoolId: schoolId,
          tripId: tripId,
          routeId: routeId,
          tripStatus: tripStatus,
          direction: direction,
          routePolyline: routePolyline,
          mapHeightFraction: 0.65,
          showExpandButton: false,
        ),
      ),
    );
  }
}

/// "Drop off all", shown only while there is actually someone aboard.
///
/// Dropping off is the one action a driver repeats once per child at the
/// same moment — everyone gets off at the school gate together — so doing
/// it one row at a time is both slow and the easiest place to miss
/// somebody. Missing somebody matters: a student left marked on board is
/// recorded as collected and never handed over, and
/// [checkTripCompletion] will (correctly) refuse to close the trip until
/// that is resolved. This is the fix for the common case, not a shortcut
/// past the check.
class _DropOffAllButton extends StatelessWidget {
  const _DropOffAllButton({
    required this.onBoard,
    required this.students,
    required this.tripStatus,
    required this.onConfirmed,
    this.busy = false,
  });

  final Set<String> onBoard;
  final Map<String, Student> students;
  final TripStatus tripStatus;
  final void Function(Set<String> studentIds) onConfirmed;
  // The batch drop-off is in flight — spin and take no second tap
  // (note 4): the batch writes one transaction per student, so a
  // double-tap used to re-run the whole batch against the same trip.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    // Boarding and drop-off are only writable while the trip is active —
    // the same condition firestore.rules enforces — so the button simply
    // isn't there otherwise.
    if (onBoard.isEmpty || tripStatus != TripStatus.active) {
      return const SizedBox.shrink();
    }

    final names = onBoard
        .map((id) => students[id]?.name)
        .whereType<String>()
        .toList();

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: SizedBox(
        width: double.infinity,
        // Sized like the row actions it stands in for: this one tap hands
        // over every child still aboard, so it is not a quiet text button.
        child: DriverSecondaryAction(
          icon: Icons.done_all_rounded,
          tone: context.appColors.info,
          label: S(
            'Drop off all (${onBoard.length})',
            'إنزال الكل (${onBoard.length})',
            fr: 'Faire descendre tout le monde (${onBoard.length})',
            es: 'Bajar a todos (${onBoard.length})',
          ).of(context),
          loading: busy,
          onPressed: busy
              ? null
              : () async {
                  final confirmed = await showAppConfirmDialog(
                    context,
                    title: const S(
                      'Drop off everyone on board',
                      'إنزال كل اللي في الأتوبيس',
                      fr: 'Faire descendre tous les passagers',
                      es: 'Bajar a todos los pasajeros',
                    ).of(context),
                    message: S(
                      'Record ${onBoard.length} student(s) as handed over now?'
                          '${names.isEmpty ? '' : '\n\n${names.join('\n')}'}',
                      'تسجّل نزول ${onBoard.length} طالب دلوقتي؟'
                          '${names.isEmpty ? '' : '\n\n${names.join('\n')}'}',
                      fr:
                          'Enregistrer ${onBoard.length} élève(s) comme remis '
                          'maintenant ?'
                          '${names.isEmpty ? '' : '\n\n${names.join('\n')}'}',
                      es:
                          '¿Registrar ahora la entrega de ${onBoard.length} '
                          'alumno(s)?'
                          '${names.isEmpty ? '' : '\n\n${names.join('\n')}'}',
                    ).of(context),
                    confirmLabel: const S(
                      'Drop off all',
                      'إنزال الكل',
                      fr: 'Tout valider',
                      es: 'Bajar a todos',
                    ).of(context),
                  );
                  if (confirmed == true) onConfirmed(onBoard);
                },
        ),
      ),
    );
  }
}
