import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:geolocator/geolocator.dart';
// `hide TextDirection`: intl exports its own bidi `TextDirection` enum,
// which would otherwise collide with the `dart:ui`/Flutter one used below
// to force timestamps to render LTR inside an Arabic layout (RTL rule in
// design-system/MASTER.md §13).
import 'package:intl/intl.dart' hide TextDirection;
import 'package:school_shared/school_shared.dart';

import '../../../design/driver_design.dart';
import '../../emergencies/presentation/sos_button.dart';

import '../../emergencies/data/emergencies_repository.dart';
import '../../incidents/presentation/report_incident_dialog.dart';
import '../../inspections/data/inspections_repository.dart';
import '../../inspections/domain/inspection_checklist.dart';
import '../../inspections/presentation/inspection_checklist_page.dart';
import '../../schools/data/schools_repository.dart';
import '../../students/data/students_repository.dart';
import '../../trips/data/stop_order_repository.dart';
import '../../trips/data/trip_location_repository.dart';
import '../../trips/data/trips_repository.dart';
import '../../trips/domain/trip_completion_guard.dart';
import '../../trips/domain/trip_detail_mode.dart';
import '../../trips/presentation/bloc/trips_bloc.dart';
import '../../trips/presentation/stop_order_view.dart';
import '../../../tracking/domain/driver_tracking_status.dart';
import '../../../tracking/presentation/driver_tracking_banner.dart';

/// One trip's real workspace (Feature: driver app reorganization) — a full
/// screen rather than a card buried in a scrolling stack of every other
/// trip. A driver mid-route needs exactly one thing on screen: this trip,
/// its map, its next action, and its students — not that plus three other
/// cards competing for the same scroll. Reached by tapping a trip in the
/// list (`_TripCard` in driver_home_page.dart), which stays a compact
/// summary specifically so this is the only place any of this detail
/// lives.
///
/// Large, plain controls throughout — no icon-only buttons, no menus for
/// anything that happens more than rarely — because this app's driver
/// audience skews toward low literacy: a button that only makes sense once
/// you've read and understood a label is a worse button here than
/// elsewhere.
class TripDetailPage extends StatefulWidget {
  const TripDetailPage({super.key, required this.schoolId, required this.trip});

  final String schoolId;
  // The trip as it was the moment this page was opened — used as the very
  // first frame's content (and as a fallback if the live stream below
  // hasn't emitted yet) so the page never opens blank, but never read
  // again after that: see _TripDetailPageState's own doc comment.
  final SchoolTrip trip;

  @override
  State<TripDetailPage> createState() => _TripDetailPageState();
}

class _TripDetailPageState extends State<TripDetailPage> {
  // A page reached by pushing one specific trip previously just held that
  // trip as a static, never-updated snapshot — so `routePolyline`, which
  // functions/src/index.ts writes *after* the very stop-order change that
  // opens this page, could never actually reach it: the driver had to
  // fully back out and reopen the trip to see a route the admin and
  // parent apps (which both watch a live query, not a static object) show
  // immediately. Watching the same document here instead is the fix.
  late final Stream<SchoolTrip?> _tripStream = TripsRepository().watchTrip(
    schoolId: widget.schoolId,
    tripId: widget.trip.id,
  );

  // Students this driver has reported "not at their stop" during this
  // viewing of the trip. `_passesCompletionGuard` needs this: a driver
  // cannot read `attendanceRecords` back after writing it (see
  // StopOrderView.onAbsenceReported), so this in-memory set — filled by
  // StopOrderView's own callback as reports succeed — is the only place
  // that fact exists for the guard to check. Held here rather than on
  // StopOrderView's own state because that widget is rebuilt/replaced by
  // trip status changes this page's StreamBuilder reacts to, while this
  // State outlives all of them for as long as the driver has this trip
  // open.
  final _driverReportedAbsentIds = <String>{};

  /// The trip status the last build saw, so the page can notice the two
  /// transitions the driver must be told about out loud: into an
  /// emergency (the banner below already shows, so nothing extra happens
  /// here) and out of one — when the school resolves it, the trip resumes
  /// and a one-time "resolved" banner is shown. Bookkeeping only; the
  /// banner itself is flipped in a post-frame callback, never during
  /// build.
  TripStatus? _previousTripStatus;
  bool _showEmergencyResolvedBanner = false;

  void _noteTripStatusTransition(TripStatus status) {
    final previous = _previousTripStatus;
    _previousTripStatus = status;
    if (previous == null || previous == status) return;
    if (previous == TripStatus.emergency &&
        (status == TripStatus.active || status == TripStatus.paused)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _showEmergencyResolvedBanner = true);
      });
    } else if (status == TripStatus.emergency ||
        status == TripStatus.completed ||
        status == TripStatus.cancelled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _showEmergencyResolvedBanner = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<SchoolTrip?>(
      stream: _tripStream,
      initialData: widget.trip,
      builder: (context, snapshot) {
        final trip = snapshot.data ?? widget.trip;
        final schoolId = widget.schoolId;
        final isEmergency = trip.status == TripStatus.emergency;
        _noteTripStatusTransition(trip.status);
        final actions = _TripActions(
          schoolId: schoolId,
          trip: trip,
          driverReportedAbsentIds: _driverReportedAbsentIds,
        );
        // Which driver actions are in flight right now (notes 3/4): the
        // bottom bar spins the exact button that was tapped and ignores a
        // second tap on it until the first finishes — a tap that does
        // Firestore work with no visible acknowledgement is what made
        // Pause/Resume look "missed" in the 27 Nov test. The select only
        // rebuilds this page when the busy set itself changes (the bloc
        // replaces the set instance on every change, never mutates it).
        final busyActions = context.select<TripsBloc, Set<String>>((bloc) {
          final state = bloc.state;
          return state is TripsLoaded ? state.busyActions : const <String>{};
        });
        final bottomActions = actions.bottomActions(context, busyActions);

        return Scaffold(
          appBar: AppBar(
            title: Text(
              trip.routeName.isEmpty
                  ? S(
                      'Route ${trip.routeId}',
                      'خط سير ${trip.routeId}',
                      fr: 'Route ${trip.routeId}',
                      es: 'Ruta ${trip.routeId}',
                    ).of(context)
                  : trip.routeName,
            ),
          ),
          // Lost in the move from the old inline trip card to this
          // dedicated page: the list page's own BlocConsumer showed action
          // errors as a snackbar, but that page stays mounted *underneath*
          // this one (it's reached via Navigator.push, not a replacement),
          // so its snackbar — if it even fires while off-screen — renders
          // on a Scaffold the driver can't see. A failed "Start trip"
          // (wrong pre-trip inspection state, a denied location
          // permission, anything else `_runAction` catches) previously
          // showed nothing at all here. This is the same error-listening
          // the list page has, just scoped to whichever page is actually
          // in front of the driver.
          body: BlocListener<TripsBloc, TripsState>(
            listenWhen: (previous, current) {
              final prevTracking = previous is TripsLoaded
                  ? previous.trackingStatus
                  : DriverTrackingStatus.stopped;
              final currTracking = current is TripsLoaded
                  ? current.trackingStatus
                  : DriverTrackingStatus.stopped;
              final hasNewError =
                  current is TripsLoaded && current.actionError != null;
              return hasNewError || prevTracking != currTracking;
            },
            listener: (context, state) {
              if (state is! TripsLoaded) return;
              if (state.actionError != null) {
                final code = state.actionErrorCode;
                // A null code means the failure wasn't a
                // TripOperationException (a raw Firestore or network
                // error, say) — those carry no typed identity to
                // translate, so the original text is all there is.
                AppSnackbar.error(
                  context,
                  code != null
                      ? tripOperationErrorMessage(code, context)
                      : state.actionError!,
                );
                return;
              }
              final presentation = driverTrackingStatusPresentation(
                state.trackingStatus,
                context,
              );
              if (presentation == null) return;
              // A live position that has actually arrived clears the
              // permission signal even if the recorded status still says
              // denied (note 34) — the trip is being tracked, so there is
              // nothing left to warn about. Other failures (stale, network,
              // recovered) are unaffected by this gate.
              if (state.trackingStatus.isPermissionProblem &&
                  !shouldShowLocationPermissionProblem(
                    state.trackingStatus,
                    hasLivePosition: state.hasLivePosition,
                  )) {
                return;
              }
              // Web, permanently denied: the browser will never prompt
              // again, so the re-enable steps go in a dialog instead of a
              // snackbar whose "Open settings" action would throw
              // UnsupportedError on the web.
              if (trackingStatusNeedsBrowserInstructions(
                state.trackingStatus,
              )) {
                unawaited(showWebLocationPermissionInstructions(context));
                return;
              }
              // Same "give a real next step, not just a message" treatment
              // as the trip list's own identical listener.
              final needsSettings = driverTrackingNeedsSettingsAction(
                state.trackingStatus,
              );
              final settingsLabel = needsSettings
                  ? const S(
                      'Open settings',
                      'فتح الإعدادات',
                      fr: 'Ouvrir les réglages',
                      es: 'Abrir configuración',
                    ).of(context)
                  : null;
              void openSettings() {
                unawaited(openLocationRecovery(context, state.trackingStatus));
              }

              switch (presentation.tone) {
                case DriverTrackingTone.error:
                  AppSnackbar.error(
                    context,
                    presentation.message,
                    actionLabel: settingsLabel,
                    onAction: needsSettings ? openSettings : null,
                  );
                case DriverTrackingTone.warning:
                  AppSnackbar.warning(
                    context,
                    presentation.message,
                    actionLabel: settingsLabel,
                    onAction: needsSettings ? openSettings : null,
                  );
                case DriverTrackingTone.success:
                  AppSnackbar.success(context, presentation.message);
              }
            },
            // The map is this screen's main content once a trip is moving —
            // a driver glances at it far more than at any button — so it
            // sits right under the header, sized generously, with the
            // (rarely-tapped) actions collapsed into compact rows below it
            // rather than four full-width buttons pushing the map down and
            // small (Feature: driver app reorganization).
            child: ListView(
              // Plain `lg` on every side: SOS moved from floating over
              // this list to docked inside DriverActionBar below, and
              // Scaffold already keeps the body clear of its own
              // bottomNavigationBar (which in turn clears the system
              // gesture inset itself — see DriverActionBar) — nothing
              // here needs to reserve extra space for either anymore.
              padding: const EdgeInsets.all(AppSpacing.lg),
              children: [
                if (isEmergency) ...[
                  _ActiveEmergencyBanner(schoolId: schoolId, tripId: trip.id),
                  const SizedBox(height: AppSpacing.md),
                ],
                // Shown once, when the school resolves the emergency and
                // the trip resumes: the driver was watching a trip with
                // only Complete/Cancel and no signal anything changed, so
                // the resumed state — and the four buttons coming back —
                // is announced, not left to be discovered.
                if (_showEmergencyResolvedBanner &&
                    (trip.status == TripStatus.active ||
                        trip.status == TripStatus.paused)) ...[
                  DriverAlertBanner(
                    level: DriverAlertLevel.info,
                    title: const S(
                      'Emergency resolved',
                      'تم حل الطوارئ',
                      fr: 'Urgence résolue',
                      es: 'Emergencia resuelta',
                    ).of(context),
                    message: const S(
                      'Your school resolved the emergency — the trip has resumed.',
                      'مدرستك حلّت الطوارئ — الرحلة مستأنفة.',
                      fr: "Votre école a résolu l'urgence — le trajet a repris.",
                      es: 'Tu escuela resolvió la emergencia — el viaje se reanudó.',
                    ).of(context),
                    actionLabel: const S(
                      'Dismiss',
                      'إغلاق',
                      fr: 'Fermer',
                      es: 'Cerrar',
                    ).of(context),
                    onAction: () =>
                        setState(() => _showEmergencyResolvedBanner = false),
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                _TripSummaryHeader(trip: trip),
                // The stop list a detail page shows depends on where the
                // trip is (notes 21, 24): a finished trip's read-only
                // record, the planned students and pickup points before
                // the trip starts (no stop order exists yet), the live
                // order while it runs. Before this change a finished or
                // scheduled trip showed the header and nothing else.
                if (tripDetailStopOrderMode(trip.status) ==
                    TripDetailStopOrderMode.live) ...[
                  const SizedBox(height: AppSpacing.md),
                  StopOrderView(
                    key: ValueKey('stops-${trip.id}'),
                    schoolId: schoolId,
                    tripId: trip.id,
                    routeId: trip.routeId,
                    tripStatus: trip.status,
                    direction: trip.direction,
                    routePolyline: trip.routePolyline,
                    onAbsenceReported: _driverReportedAbsentIds.add,
                  ),
                ],
                if (tripDetailStopOrderMode(trip.status) ==
                    TripDetailStopOrderMode.readOnly) ...[
                  const SizedBox(height: AppSpacing.md),
                  _CompletedTripSummary(trip: trip),
                  const SizedBox(height: AppSpacing.md),
                  StopOrderView(
                    key: ValueKey('stops-${trip.id}'),
                    schoolId: schoolId,
                    tripId: trip.id,
                    routeId: trip.routeId,
                    tripStatus: trip.status,
                    direction: trip.direction,
                    routePolyline: trip.routePolyline,
                    readOnly: true,
                    onAbsenceReported: _driverReportedAbsentIds.add,
                  ),
                ],
                if (tripDetailStopOrderMode(trip.status) ==
                    TripDetailStopOrderMode.planned) ...[
                  const SizedBox(height: AppSpacing.md),
                  _PlannedStopsSection(
                    schoolId: schoolId,
                    routeId: trip.routeId,
                  ),
                ],
                ...actions.safetyActions(context),
              ],
            ),
          ),
          // The forward step is docked rather than left at the end of a
          // scroll that contains a map and every student on the trip: mid
          // route the driver reaches for "Complete"/"Resume" without
          // hunting for it, at any scroll position.
          bottomNavigationBar: bottomActions.isEmpty
              ? null
              : DriverActionBar(
                  // Docked beside the forward step rather than floating
                  // over the page: a floating SOS is pinned to the
                  // viewport while the content scrolls under it, and it
                  // spent most scroll positions sitting on top of "Drop
                  // off all".
                  leading:
                      trip.status == TripStatus.active ||
                          trip.status == TripStatus.paused
                      ? SosButton(
                          schoolId: schoolId,
                          tripId: trip.id,
                          compact: true,
                        )
                      : null,
                  children: bottomActions,
                ),
        );
      },
    );
  }
}

/// The one dot+label pattern (`StatusBadge`) is reused for every trip status,
/// so the tone here is the single source of truth for what each status
/// means at a glance. `info` covers both "starting" and "active" (en route)
/// per design-system/MASTER.md §2; `error` is deliberately never used here —
/// it's reserved for genuine failures, not normal trip states, even
/// terminal ones like `cancelled`.
StatusTone tripStatusTone(TripStatus status) => switch (status) {
  TripStatus.scheduled => StatusTone.neutral,
  TripStatus.starting => StatusTone.info,
  TripStatus.active => StatusTone.info,
  TripStatus.paused => StatusTone.warning,
  TripStatus.completed => StatusTone.success,
  TripStatus.cancelled => StatusTone.neutral,
  TripStatus.emergency => StatusTone.emergency,
};

String tripStatusLabel(TripStatus status, BuildContext context) =>
    switch (status) {
      TripStatus.scheduled => const S(
        'Scheduled',
        'مجدولة',
        fr: 'Prévu',
        es: 'Programado',
      ).of(context),
      TripStatus.starting => const S(
        'Starting',
        'جاري البدء',
        fr: 'Démarrage',
        es: 'Iniciando',
      ).of(context),
      TripStatus.active => const S(
        'En route',
        'في الطريق',
        fr: 'En route',
        es: 'En camino',
      ).of(context),
      TripStatus.paused => const S(
        'Paused',
        'متوقفة مؤقتاً',
        fr: 'En pause',
        es: 'Pausado',
      ).of(context),
      TripStatus.completed => const S(
        'Completed',
        'مكتملة',
        fr: 'Terminé',
        es: 'Completado',
      ).of(context),
      TripStatus.cancelled => const S(
        'Cancelled',
        'ملغاة',
        fr: 'Annulé',
        es: 'Cancelado',
      ).of(context),
      TripStatus.emergency => const S(
        'Emergency',
        'حالة طوارئ',
        fr: 'Urgence',
        es: 'Emergencia',
      ).of(context),
    };

/// What this trip *is*, in the order a driver asks it: which state am I in,
/// where am I going, which bus, and when was it due.
///
/// Drawn as one accented card rather than the previous loose stack of
/// icon-and-text rows: the accent colour is the trip's own urgency, so the
/// screen announces "you are mid-route" or "this is finished" before a
/// single word is read.
class _TripSummaryHeader extends StatelessWidget {
  const _TripSummaryHeader({required this.trip});

  final SchoolTrip trip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final urgency = DriverUrgencyX.ofTrip(trip.status);
    final accent = urgency.color(colors);

    return DriverSurface(
      accent: urgency.isProminent ? accent : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  trip.direction == TripDirection.returnTrip
                      ? const S(
                          'Return home',
                          'رجوع للمنزل',
                          fr: 'Retour à la maison',
                          es: 'Regreso a casa',
                        ).of(context)
                      : const S(
                          'To school',
                          'للمدرسة',
                          fr: "Vers l'école",
                          es: 'A la escuela',
                        ).of(context),
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              DriverStatusPill(
                label: tripStatusLabel(trip.status, context),
                tone: tripStatusTone(trip.status),
              ),
              // Note 26: a scheduled trip whose start time has passed
              // (beyond the 10-minute grace) is late — the driver and the
              // admin see the same flag, from the same shared rule.
              if (isTripLikelyDelayed(
                status: trip.status,
                scheduledAt: trip.scheduledAt,
              )) ...[
                const SizedBox(width: AppSpacing.sm),
                DriverStatusPill(
                  label: const S(
                    'Late',
                    'متأخرة',
                    fr: 'En retard',
                    es: 'Atrasado',
                  ).of(context),
                  tone: StatusTone.warning,
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          DriverPanel(
            child: Row(
              children: [
                Expanded(
                  child: _HeaderFact(
                    icon: Icons.directions_bus_rounded,
                    label: const S(
                      'Bus',
                      'الأتوبيس',
                      fr: 'Bus',
                      es: 'Autobús',
                    ).of(context),
                    value: '${trip.busName} (${trip.busPlateNumber})',
                  ),
                ),
                Container(
                  width: 1,
                  height: 34,
                  color: colors.border,
                  margin: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                ),
                Expanded(
                  child: _HeaderFact(
                    icon: Icons.schedule_rounded,
                    label: const S(
                      'Scheduled',
                      'الموعد',
                      fr: 'Prévu',
                      es: 'Programado',
                    ).of(context),
                    // A time reads the same way in every language, so it
                    // stays LTR inside an Arabic layout (MASTER.md §13).
                    valueDirection: TextDirection.ltr,
                    value: DateFormat.jm().format(trip.scheduledAt),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One labelled fact in the trip header — the label small and quiet, the
/// value large enough to read without stopping.
class _HeaderFact extends StatelessWidget {
  const _HeaderFact({
    required this.icon,
    required this.label,
    required this.value,
    this.valueDirection,
  });

  final IconData icon;
  final String label;
  final String value;
  final TextDirection? valueDirection;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final valueText = Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w700),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(icon, size: 15, color: colors.textMuted),
            const SizedBox(width: AppSpacing.xs),
            Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.textMuted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        valueDirection == null
            ? valueText
            : Directionality(textDirection: valueDirection!, child: valueText),
      ],
    );
  }
}

/// What a finished trip *was* (note 21): when it started, when it
/// finished, and how long it ran. A completed trip with no start time
/// (it should not happen — completing requires an active trip) simply
/// shows the facts it has; a trip with neither time renders nothing.
class _CompletedTripSummary extends StatelessWidget {
  const _CompletedTripSummary({required this.trip});

  final SchoolTrip trip;

  @override
  Widget build(BuildContext context) {
    final startedAt = trip.startedAt;
    final completedAt = trip.completedAt;
    if (startedAt == null && completedAt == null) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final timeStyle = theme.textTheme.bodyLarge?.copyWith(
      fontWeight: FontWeight.w700,
    );
    return DriverPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            const S(
              'Trip summary',
              'ملخص الرحلة',
              fr: 'Résumé du trajet',
              es: 'Resumen del viaje',
            ).of(context),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          if (startedAt != null)
            _SummaryRow(
              label: const S(
                'Started',
                'بدأت',
                fr: 'Début',
                es: 'Inicio',
              ).of(context),
              child: Text(DateFormat.jm().format(startedAt), style: timeStyle),
            ),
          if (completedAt != null) ...[
            if (startedAt != null) const SizedBox(height: AppSpacing.sm),
            _SummaryRow(
              label: const S(
                'Finished',
                'انتهت',
                fr: 'Terminé',
                es: 'Terminado',
              ).of(context),
              child: Text(
                DateFormat.jm().format(completedAt),
                style: timeStyle,
              ),
            ),
          ],
          if (startedAt != null && completedAt != null) ...[
            const SizedBox(height: AppSpacing.sm),
            _SummaryRow(
              label: const S(
                'Duration',
                'المدة',
                fr: 'Durée',
                es: 'Duración',
              ).of(context),
              child: Text(
                _formatDuration(completedAt.difference(startedAt)),
                style: timeStyle,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String _formatDuration(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  if (hours > 0) return '${hours}h ${minutes}m';
  return '${minutes}m';
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    return Row(
      children: [
        SizedBox(
          width: 90,
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.textMuted,
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

/// What a scheduled trip *will* be (note 24): the route's students and
/// their pickup places, listed before the trip starts. No stop order
/// exists yet — it is computed when the trip starts — so this is a plan,
/// not a timeline: it says so, and it never shows Board/Drop actions.
///
/// The pickup place is shown as the place it actually is ([PlaceLabel]
/// reverse-geocodes the stored coordinates) rather than two decimal
/// numbers, which tell a driver nothing about where to go.
class _PlannedStopsSection extends StatelessWidget {
  const _PlannedStopsSection({required this.schoolId, required this.routeId});

  final String schoolId;
  final String routeId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    return DriverPanel(
      child: StreamBuilder<List<Student>>(
        stream: StudentsRepository().watchStudentsForRoute(
          schoolId: schoolId,
          routeId: routeId,
        ),
        builder: (context, snapshot) {
          final students = snapshot.data ?? const <Student>[];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      const S(
                        'Planned stops',
                        'المحطات المخططة',
                        fr: 'Arrêts prévus',
                        es: 'Paradas previstas',
                      ).of(context),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  DriverStatusPill(
                    label: '${students.length}',
                    tone: StatusTone.neutral,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                const S(
                  'The pickup order is computed when the trip starts.',
                  'ترتيب الاستلام بيتحسب لما الرحلة تبدأ.',
                  fr: "L'ordre de ramassage est calculé au démarrage du trajet.",
                  es: 'El orden de recogida se calcula cuando inicia el viaje.',
                ).of(context),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textMuted,
                ),
              ),
              if (snapshot.connectionState == ConnectionState.waiting) ...[
                const SizedBox(height: AppSpacing.md),
                const Center(child: CircularProgressIndicator()),
              ] else if (students.isEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                Text(
                  const S(
                    'No students on this route yet.',
                    'لسه مفيش طلاب على الخط ده.',
                    fr: 'Aucun élève sur cet itinéraire pour le moment.',
                    es: 'Aún no hay alumnos en esta ruta.',
                  ).of(context),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.textMuted,
                  ),
                ),
              ] else ...[
                const SizedBox(height: AppSpacing.md),
                for (final student in students) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.person_rounded,
                        size: 18,
                        color: colors.textMuted,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              student.name,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (student.hasLocation)
                              PlaceLabel(
                                latitude: student.latitude!,
                                longitude: student.longitude!,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.textMuted,
                                ),
                              )
                            else
                              Text(
                                const S(
                                  'Pickup point not set',
                                  'نقطة الاستلام مش متحددة',
                                  fr: 'Point de ramassage non défini',
                                  es: 'Punto de recogida sin definir',
                                ).of(context),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.textMuted,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (student != students.last)
                    const SizedBox(height: AppSpacing.sm),
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}

/// The trip's controls, split by how often a driver touches them and how
/// much it matters if they touch one by accident.
///
/// * [bottomActions] — the forward step (start/resume/complete) plus the
///   one reversible companion (pause/cancel). Docked at the bottom of the
///   screen, because this is what the driver opened the trip to do.
/// * [safetyActions] — reporting an incident, or raising an emergency with
///   a type and a note. Kept in the body under their own heading, so
///   neither can be hit while reaching for "Complete" — the fast path for a
///   real emergency is the held SOS button, not these.
///
/// The state machine behind them is untouched: each still dispatches
/// exactly the event it did before, and `_startTrip`/`_completeTrip` still
/// run the same inspection, start-window and completion-guard checks.
class _TripActions {
  const _TripActions({
    required this.schoolId,
    required this.trip,
    required this.driverReportedAbsentIds,
  });

  final String schoolId;
  final SchoolTrip trip;

  // See _TripDetailPageState._driverReportedAbsentIds — passed in because
  // this class is rebuilt fresh on every `build()` and so cannot hold it
  // itself.
  final Set<String> driverReportedAbsentIds;

  List<Widget> bottomActions(BuildContext context, Set<String> busyActions) {
    final bloc = context.read<TripsBloc>();
    final colors = context.appColors;

    DriverPrimaryAction primary(
      String label,
      IconData icon,
      VoidCallback onPressed, {
      Color? tone,
      bool loading = false,
    }) => DriverPrimaryAction(
      label: label,
      icon: icon,
      tone: tone,
      loading: loading,
      // A busy button takes no second tap: the bloc drops a duplicate
      // event for the same action anyway, but the tap must never reach
      // it — the driver has to see the spinner, not a dead-looking
      // button that invites another tap (notes 3/4).
      onPressed: loading ? null : onPressed,
    );

    DriverSecondaryAction cancel() {
      final busy = busyActions.contains(TripActionKeys.cancel);
      return DriverSecondaryAction(
        label: const S(
          'Cancel trip',
          'إلغاء الرحلة',
          fr: 'Annuler le trajet',
          es: 'Cancelar viaje',
        ).of(context),
        icon: Icons.close_rounded,
        tone: colors.error,
        loading: busy,
        onPressed: busy
            ? null
            : () => bloc.add(
                TripCancelRequested(schoolId: schoolId, tripId: trip.id),
              ),
      );
    }

    switch (trip.status) {
      case TripStatus.scheduled:
        return [
          primary(
            const S(
              'Start trip',
              'ابدأ الرحلة',
              fr: 'Démarrer le trajet',
              es: 'Iniciar viaje',
            ).of(context),
            Icons.play_arrow_rounded,
            () => _startTrip(context, alreadyStarting: false),
            loading: busyActions.contains(TripActionKeys.start),
          ),
        ];
      case TripStatus.starting:
        return [
          primary(
            const S(
              'Continue starting',
              'كمّل البدء',
              fr: 'Continuer le démarrage',
              es: 'Continuar el inicio',
            ).of(context),
            Icons.play_arrow_rounded,
            () => _startTrip(context, alreadyStarting: true),
            loading: busyActions.contains(TripActionKeys.start),
          ),
        ];
      case TripStatus.active:
        final pauseBusy = busyActions.contains(TripActionKeys.pause);
        return [
          primary(
            const S(
              'Complete trip',
              'إنهاء الرحلة',
              fr: 'Terminer le trajet',
              es: 'Completar viaje',
            ).of(context),
            Icons.check_rounded,
            () => _completeTrip(context),
            loading: busyActions.contains(TripActionKeys.complete),
          ),
          DriverSecondaryAction(
            label: const S(
              'Pause',
              'وقف مؤقت',
              fr: 'Pause',
              es: 'Pausar',
            ).of(context),
            icon: Icons.pause_rounded,
            loading: pauseBusy,
            onPressed: pauseBusy
                ? null
                : () => bloc.add(
                    TripPauseRequested(schoolId: schoolId, tripId: trip.id),
                  ),
          ),
        ];
      case TripStatus.paused:
        return [
          primary(
            const S(
              'Resume trip',
              'استكمال الرحلة',
              fr: 'Reprendre le trajet',
              es: 'Reanudar viaje',
            ).of(context),
            Icons.play_arrow_rounded,
            () => bloc.add(
              TripResumeRequested(schoolId: schoolId, tripId: trip.id),
            ),
            loading: busyActions.contains(TripActionKeys.resume),
          ),
          cancel(),
        ];
      case TripStatus.emergency:
        return [
          primary(
            const S(
              'Complete trip',
              'إنهاء الرحلة',
              fr: 'Terminer le trajet',
              es: 'Completar viaje',
            ).of(context),
            Icons.check_rounded,
            () => _completeTrip(context),
            tone: colors.emergency,
            loading: busyActions.contains(TripActionKeys.complete),
          ),
          cancel(),
        ];
      case TripStatus.completed:
      case TripStatus.cancelled:
        return const [];
    }
  }

  List<Widget> safetyActions(BuildContext context) {
    final bloc = context.read<TripsBloc>();
    final colors = context.appColors;
    final live =
        trip.status == TripStatus.active ||
        trip.status == TripStatus.paused ||
        trip.status == TripStatus.emergency;
    if (!live) return const [];

    return [
      const SizedBox(height: AppSpacing.xl),
      DriverSection(
        title: const S(
          'Report a problem',
          'الإبلاغ عن مشكلة',
          fr: 'Signaler un problème',
          es: 'Reportar un problema',
        ).of(context),
        subtitle: const S(
          'For anything that needs a record. In a real emergency, hold the '
              'SOS button instead.',
          'لأي حاجة محتاجة تتسجّل. في حالة طوارئ حقيقية، اضغط مطولاً على زر '
              'الطوارئ بدل كده.',
          fr:
              "Pour tout ce qui doit être consigné. En cas d'urgence réelle, "
              'maintenez plutôt le bouton SOS.',
          es:
              'Para todo lo que deba quedar registrado. En una emergencia '
              'real, mantén pulsado el botón SOS.',
        ).of(context),
      ),
      const SizedBox(height: AppSpacing.sm),
      SizedBox(
        width: double.infinity,
        child: DriverSecondaryAction(
          label: const S(
            'Report incident',
            'الإبلاغ عن حادثة',
            fr: 'Signaler un incident',
            es: 'Reportar incidente',
          ).of(context),
          icon: Icons.assignment_late_outlined,
          tone: colors.info,
          onPressed: () => showReportIncidentDialog(
            context,
            schoolId: schoolId,
            tripId: trip.id,
            busId: trip.busId,
            routeId: trip.routeId,
          ),
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      SizedBox(
        width: double.infinity,
        child: DriverSecondaryAction(
          label: const S(
            'Emergency with details',
            'طوارئ مع التفاصيل',
            fr: 'Urgence avec détails',
            es: 'Emergencia con detalles',
          ).of(context),
          icon: Icons.warning_amber_rounded,
          tone: colors.emergency,
          onPressed: () => _reportEmergency(
            context,
            bloc: bloc,
            schoolId: schoolId,
            tripId: trip.id,
          ),
        ),
      ),
    ];
  }

  /// "Start" no longer starts anything on its own: a trip cannot begin
  /// without a *passed* pre-trip inspection on record for it (Feature:
  /// Vehicle Pre/Post Inspection). If one already exists, this is exactly
  /// the old one-tap start; if not, the checklist opens first and the trip
  /// only starts when it comes back passed.
  Future<bool> _blockedByStartWindow(BuildContext context) async {
    final school = await SchoolsRepository()
        .watchSchool(schoolId: schoolId)
        .first;
    final windowMinutes = school?.tripStartWindowMinutes;
    if (windowMinutes == null) return false;

    final earliest = trip.scheduledAt.subtract(
      Duration(minutes: windowMinutes),
    );
    if (!DateTime.now().isBefore(earliest)) return false;

    if (!context.mounted) return true;
    final timeFormat = DateFormat.jm();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          const S(
            "You can't start this trip yet",
            'لسه معندكش تبدأ الرحلة',
            fr: 'Vous ne pouvez pas encore démarrer ce trajet',
            es: 'Aún no puedes iniciar este viaje',
          ).of(dialogContext),
        ),
        content: Directionality(
          textDirection: TextDirection.ltr,
          child: Text(
            S(
              'Scheduled for ${timeFormat.format(trip.scheduledAt)}. '
                  'Your school allows starting from ${timeFormat.format(earliest)} '
                  'onward.',
              'مجدولة الساعة ${timeFormat.format(trip.scheduledAt)}. '
                  'مدرستك بتسمح بالبدء من الساعة ${timeFormat.format(earliest)}.',
              fr:
                  'Prévu pour ${timeFormat.format(trip.scheduledAt)}. '
                  'Votre école autorise le démarrage à partir de '
                  '${timeFormat.format(earliest)}.',
              es:
                  'Programado para las '
                  '${timeFormat.format(trip.scheduledAt)}. Tu escuela '
                  'permite iniciar a partir de las '
                  '${timeFormat.format(earliest)}.',
            ).of(dialogContext),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(
              const S('OK', 'تمام', fr: 'OK', es: 'Aceptar').of(dialogContext),
            ),
          ),
        ],
      ),
    );
    return true;
  }

  Future<void> _startTrip(
    BuildContext context, {
    required bool alreadyStarting,
  }) async {
    final bloc = context.read<TripsBloc>();

    // The permission prompt goes here, on this tap, before any Firestore
    // read or inspection page can let the tap's user activation lapse: on
    // the web the browser only prompts for a getCurrentPosition() call
    // made from a gesture. A denial stops here — the trip stays
    // scheduled, instead of stranding in `starting` as it used to.
    final permission = await bloc.requestLocationPermissionFromUserGesture();
    if (!context.mounted) return;
    if (permission == LocationPermission.deniedForever) {
      if (trackingStatusNeedsBrowserInstructions(
        DriverTrackingStatus.permissionPermanentlyDenied,
      )) {
        await showWebLocationPermissionInstructions(context);
      } else {
        AppSnackbar.error(
          context,
          driverTrackingStatusPresentation(
            DriverTrackingStatus.permissionPermanentlyDenied,
            context,
          )!.message,
          actionLabel: const S(
            'Open settings',
            'فتح الإعدادات',
            fr: 'Ouvrir les réglages',
            es: 'Abrir configuración',
          ).of(context),
          onAction: () => unawaited(
            openLocationRecovery(
              context,
              DriverTrackingStatus.permissionPermanentlyDenied,
            ),
          ),
        );
      }
      return;
    }
    if (permission == LocationPermission.denied) {
      AppSnackbar.error(
        context,
        driverTrackingStatusPresentation(
          DriverTrackingStatus.permissionDenied,
          context,
        )!.message,
      );
      return;
    }

    if (!alreadyStarting && await _blockedByStartWindow(context)) return;
    if (!context.mounted) return;

    final bool alreadyPassed;
    try {
      alreadyPassed = await InspectionsRepository().hasPassedInspection(
        schoolId: schoolId,
        tripId: trip.id,
        type: InspectionType.pre,
      );
    } catch (error) {
      if (!context.mounted) return;
      AppSnackbar.error(context, error.toString());
      return;
    }

    if (!alreadyPassed) {
      if (!context.mounted) return;
      final passed = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => InspectionChecklistPage(
            schoolId: schoolId,
            tripId: trip.id,
            busId: trip.busId,
            type: InspectionType.pre,
          ),
        ),
      );
      if (passed != true) return;
    }

    bloc.add(
      TripStartRequested(
        schoolId: schoolId,
        tripId: trip.id,
        routeId: trip.routeId,
        alreadyStarting: alreadyStarting,
      ),
    );
  }

  /// Completing the trip is dispatched immediately — the post-trip check is
  /// offered afterwards and never gates it.
  /// Reads the live roster and position, runs [checkTripCompletion], and
  /// explains the first blocker to the driver. Returns true only when the
  /// trip is genuinely finishable.
  Future<bool> _passesCompletionGuard(BuildContext context) async {
    final stopOrderRepository = StopOrderRepository();

    final order = await stopOrderRepository
        .watchStopOrder(schoolId: schoolId, tripId: trip.id)
        .first;
    final boarded = await stopOrderRepository
        .watchBoardedStudents(schoolId: schoolId, tripId: trip.id)
        .first;
    final droppedOff = await stopOrderRepository
        .watchDroppedOffStudents(schoolId: schoolId, tripId: trip.id)
        .first;
    final school = await SchoolsRepository()
        .watchSchool(schoolId: schoolId)
        .first;
    final position = await TripLocationRepository()
        .watchTripPosition(schoolId: schoolId, tripId: trip.id)
        .first;

    // A student is accounted for either officially — a parent or the
    // school already marked them absent — or because this driver reported
    // them not at their stop this trip. Both leave a record of why the
    // child never boarded; only the second is known here rather than
    // fetched, for the reason `driverReportedAbsentIds` documents.
    final students = await StudentsRepository()
        .watchStudentsForRoute(schoolId: schoolId, routeId: trip.routeId)
        .first;
    final excused = {
      ...students
          .where((student) => student.isAbsentToday)
          .map((student) => student.id),
      ...driverReportedAbsentIds,
    };

    double? metresFromSchool;
    if (school != null && school.hasLocation && position != null) {
      metresFromSchool = haversineMeters(
        position.latitude,
        position.longitude,
        school.latitude!,
        school.longitude!,
      );
    }

    final blocker = checkTripCompletion(
      TripCompletionInputs(
        direction: trip.direction,
        stopOrder: order.where((id) => id != schoolStopId).toList(),
        boardedStudents: boarded,
        droppedOffStudents: droppedOff,
        excusedStudents: excused,
        metresFromSchool: metresFromSchool,
        schoolHasLocation: school?.hasLocation ?? false,
        hasPositionFix: position != null,
      ),
    );
    if (blocker == null) return true;
    if (!context.mounted) return false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          const S(
            "This trip isn't finished yet",
            'الرحلة لسه مخلصتش',
            fr: "Ce trajet n'est pas encore terminé",
            es: 'Este viaje aún no ha terminado',
          ).of(dialogContext),
        ),
        content: Text(_completionBlockerMessage(dialogContext, blocker)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(
              const S(
                'OK',
                'تمام',
                fr: "D'accord",
                es: 'Entendido',
              ).of(dialogContext),
            ),
          ),
        ],
      ),
    );
    return false;
  }

  String _completionBlockerMessage(
    BuildContext context,
    TripCompletionBlocker blocker,
  ) {
    return switch (blocker) {
      TripCompletionBlocker.studentsUnaccountedFor => const S(
        'Some students on this run are still waiting. Board each of them, '
            "or report the ones who weren't at their stop, before you "
            'finish.',
        'لسه في طلبة في الرحلة دي مستنيين. ركّب كل واحد فيهم، أو بلّغ عن '
            'اللي مكانوش في محطاتهم، قبل ما تنهي.',
        fr:
            "Certains élèves de cette tournée attendent encore. Faites-les "
            "monter, ou signalez ceux qui n'étaient pas à leur arrêt, avant "
            "de terminer.",
        es:
            'Todavía hay alumnos esperando en esta ruta. Súbalos a todos, o '
            'reporte a los que no estaban en su parada, antes de terminar.',
      ).of(context),
      TripCompletionBlocker.studentsStillOnBoard => const S(
        'Some students are still recorded as on the bus. Use "Drop off all" '
            'once everyone is off.',
        'لسه في طلبة مسجّلين إنهم في الأتوبيس. استخدم «إنزال الكل» بعد ما '
            'ينزلوا كلهم.',
        fr:
            'Des élèves sont encore enregistrés à bord. Utilisez « Faire '
            'descendre tout le monde » une fois que tous sont descendus.',
        es:
            'Aún hay alumnos registrados dentro del autobús. Use "Bajar a '
            'todos" cuando ya se hayan bajado.',
      ).of(context),
      TripCompletionBlocker.notAtSchool => const S(
        "The bus isn't at the school yet. A trip to school can only be "
            'finished once you have arrived.',
        'الأتوبيس لسه مش عند المدرسة. رحلة الذهاب ماتنتهيش غير لما توصل.',
        fr:
            "Le bus n'est pas encore à l'école. Un trajet vers l'école ne "
            "peut être terminé qu'une fois arrivé.",
        es:
            'El autobús aún no está en la escuela. Un viaje de ida solo '
            'puede finalizarse una vez que haya llegado.',
      ).of(context),
      TripCompletionBlocker.schoolLocationUnknown => const S(
        "Your school hasn't set its location, so arrival can't be "
            'confirmed. Ask your school administrator to set it.',
        'مدرستك مححدتش موقعها، فمش ممكن نتأكد إنك وصلت. كلّم أدمن مدرستك '
            'يحدده.',
        fr:
            "Votre école n'a pas défini sa position, l'arrivée ne peut donc "
            "pas être confirmée. Demandez à votre administrateur de la "
            "définir.",
        es:
            'Su escuela no ha definido su ubicación, así que no se puede '
            'confirmar la llegada. Pida al administrador que la defina.',
      ).of(context),
      TripCompletionBlocker.positionUnknown => const S(
        "Your location isn't available yet, so arrival can't be confirmed. "
            'Check that location is on and try again.',
        'موقعك لسه مش متاح، فمش ممكن نتأكد إنك وصلت. اتأكد إن الموقع شغال '
            'وجرب تاني.',
        fr:
            "Votre position n'est pas encore disponible, l'arrivée ne peut "
            "donc pas être confirmée. Vérifiez que la localisation est "
            "activée et réessayez.",
        es:
            'Su ubicación aún no está disponible, así que no se puede '
            'confirmar la llegada. Compruebe que la ubicación está activada '
            'e inténtelo de nuevo.',
      ).of(context),
    };
  }

  Future<void> _completeTrip(BuildContext context) async {
    // Completion freezes this trip's record as the permanent answer to
    // "where did every child end up today", so it is checked before it is
    // sent, not after — see checkTripCompletion for what each blocker means.
    if (!await _passesCompletionGuard(context)) return;
    if (!context.mounted) return;

    context.read<TripsBloc>().add(
      TripCompleteRequested(schoolId: schoolId, tripId: trip.id),
    );

    final wantsCheck = await showAppConfirmDialog(
      context,
      title: const S(
        'Post-trip inspection',
        'فحص ما بعد الرحلة',
        fr: 'Inspection après le trajet',
        es: 'Inspección después del viaje',
      ).of(context),
      message: const S(
        'Record the vehicle check for the end of this trip now?',
        'تسجّل فحص المركبة لنهاية الرحلة دي دلوقتي؟',
        fr:
            'Enregistrer maintenant le contrôle du véhicule pour la fin '
            'de ce trajet ?',
        es:
            '¿Registrar ahora la revisión del vehículo para el final de '
            'este viaje?',
      ).of(context),
      confirmLabel: const S(
        'Start check',
        'ابدأ الفحص',
        fr: 'Démarrer le contrôle',
        es: 'Iniciar revisión',
      ).of(context),
      cancelLabel: const S(
        'Not now',
        'مش دلوقتي',
        fr: 'Pas maintenant',
        es: 'Ahora no',
      ).of(context),
    );
    if (wantsCheck != true || !context.mounted) return;

    // Note 23: the checklist page pops true only when the check passed
    // and was saved — before this change its answer was thrown away, so a
    // driver who sent the inspection saw nothing at all.
    final submitted = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => InspectionChecklistPage(
          schoolId: schoolId,
          tripId: trip.id,
          busId: trip.busId,
          type: InspectionType.post,
        ),
      ),
    );
    if (submitted == true && context.mounted) {
      AppSnackbar.success(
        context,
        const S(
          'Post-trip inspection submitted.',
          'تم إرسال فحص ما بعد الرحلة.',
          fr: 'Inspection après le trajet envoyée.',
          es: 'Inspección después del viaje enviada.',
        ).of(context),
      );
    }
  }

  Future<void> _reportEmergency(
    BuildContext context, {
    required TripsBloc bloc,
    required String schoolId,
    required String tripId,
  }) async {
    final result = await showDialog<({EmergencyType type, String? note})>(
      context: context,
      builder: (_) => const _EmergencyDialog(),
    );
    if (result == null) return;

    bloc.add(
      TripEmergencyRequested(
        schoolId: schoolId,
        tripId: tripId,
        emergencyType: result.type,
        driverNote: result.note,
      ),
    );
    // The SOS button already confirms its own send this way; the dialog
    // path did not, so a driver who reported through the form saw nothing
    // at all until the trip itself flipped — the exact silence the 27
    // November test caught.
    if (!context.mounted) return;
    AppSnackbar.error(
      context,
      const S(
        'Emergency reported. Your school has been alerted.',
        'تم الإبلاغ عن حالة الطوارئ. تم تنبيه مدرستك.',
        fr: "Urgence signalée. Votre école a été alertée.",
        es: 'Emergencia reportada. Se ha alertado a tu escuela.',
      ).of(context),
    );
  }
}

String _emergencyTypeLabel(EmergencyType type, BuildContext context) {
  return switch (type) {
    EmergencyType.accident => const S(
      'Accident',
      'حادث',
      fr: 'Accident',
      es: 'Accidente',
    ).of(context),
    EmergencyType.vehicleBreakdown => const S(
      'Vehicle breakdown',
      'عطل في المركبة',
      fr: 'Panne du véhicule',
      es: 'Avería del vehículo',
    ).of(context),
    EmergencyType.medical => const S(
      'Medical',
      'حالة طبية',
      fr: 'Médical',
      es: 'Médico',
    ).of(context),
    EmergencyType.security => const S(
      'Security',
      'أمنية',
      fr: 'Sécurité',
      es: 'Seguridad',
    ).of(context),
    EmergencyType.other => const S(
      'Other',
      'أخرى',
      fr: 'Autre',
      es: 'Otro',
    ).of(context),
  };
}

/// Asks for the minimum the emergency record needs (type is required by the
/// model; a note is optional) before the driver's tap actually creates
/// anything.
class _EmergencyDialog extends StatefulWidget {
  const _EmergencyDialog();

  @override
  State<_EmergencyDialog> createState() => _EmergencyDialogState();
}

class _EmergencyDialogState extends State<_EmergencyDialog> {
  EmergencyType _type = EmergencyType.other;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: colors.emergency),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              const S(
                'Report emergency',
                'الإبلاغ عن حالة طوارئ',
                fr: 'Signaler une urgence',
                es: 'Reportar una emergencia',
              ).of(context),
            ),
          ),
        ],
      ),
      insetPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.xl,
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Every type on screen at once. This dialog opens while
              // something is already going wrong, which is the worst moment
              // to ask a driver to open a menu and read seven entries at text
              // height. The value sent to EmergenciesRepository is unchanged.
              for (final type in EmergencyType.values) ...[
                DriverChoiceRow(
                  label: _emergencyTypeLabel(type, context),
                  selected: _type == type,
                  tone: colors.emergency,
                  onTap: () => setState(() => _type = type),
                ),
                const SizedBox(height: AppSpacing.xs),
              ],
              const SizedBox(height: AppSpacing.sm),
              TextField(
                controller: _note,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: const S(
                    'Notes (optional)',
                    'ملاحظات (اختياري)',
                    fr: 'Notes (facultatif)',
                    es: 'Notas (opcional)',
                  ).of(context),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            const S(
              'Cancel',
              'إلغاء',
              fr: 'Annuler',
              es: 'Cancelar',
            ).of(context),
          ),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: colors.emergency),
          onPressed: () => Navigator.pop(context, (
            type: _type,
            note: _note.text.trim().isEmpty ? null : _note.text.trim(),
          )),
          child: Text(
            const S(
              'Report',
              'إبلاغ',
              fr: 'Signaler',
              es: 'Reportar',
            ).of(context),
          ),
        ),
      ],
    );
  }
}

/// Shown whenever this trip is in [TripStatus.emergency] and has a
/// still-active emergency record. Informational only: the driver cannot
/// resolve an emergency — only the school decides the situation is over,
/// and its resolve returns the trip to the status it had before the
/// emergency (see the admin app's EmergenciesRepository). When that
/// happens this banner disappears with the trip's own status flip, and
/// the "Emergency resolved" banner above takes over.
class _ActiveEmergencyBanner extends StatefulWidget {
  const _ActiveEmergencyBanner({required this.schoolId, required this.tripId});

  final String schoolId;
  final String tripId;

  @override
  State<_ActiveEmergencyBanner> createState() => _ActiveEmergencyBannerState();
}

class _ActiveEmergencyBannerState extends State<_ActiveEmergencyBanner> {
  // This banner previously built its stream straight from `build()`, which
  // opened (and abandoned) a fresh `watchActiveEmergency` Firestore
  // listener on every rebuild of the page above it — every stop-order or
  // trip-status change while an emergency was active, not just when the
  // emergency itself changed. `late final` here, matching the pattern the
  // rest of this app's pages already use for their own top-level streams
  // (e.g. TripDetailPage._tripStream), subscribes exactly once for the
  // lifetime of this widget instead.
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _emergencyStream =
      EmergenciesRepository().watchActiveEmergency(
        schoolId: widget.schoolId,
        tripId: widget.tripId,
      );

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _emergencyStream,
      builder: (context, snapshot) {
        final docs = snapshot.data?.docs ?? const [];
        if (docs.isEmpty) return const SizedBox.shrink();

        final emergency = SchoolEmergency.fromMap(
          docs.first.id,
          docs.first.data(),
        );

        return DriverAlertBanner(
          level: DriverAlertLevel.critical,
          title: _emergencyTypeLabel(emergency.type, context),
          message:
              emergency.driverNote ??
              const S(
                'Your school has been alerted and can see this trip.',
                'مدرستك اتنبهت وشايفة الرحلة دي.',
                fr: "Votre école a été alertée et peut voir ce trajet.",
                es: 'Tu escuela ha sido alertada y puede ver este viaje.',
              ).of(context),
        );
      },
    );
  }
}
