import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
// `hide TextDirection`: intl exports its own bidi `TextDirection` enum,
// which would otherwise collide with the `dart:ui`/Flutter one used below
// to force timestamps to render LTR inside an Arabic layout (RTL rule in
// design-system/MASTER.md §13).
import 'package:intl/intl.dart' hide TextDirection;
import 'package:school_shared/school_shared.dart';

import '../../../app/notification_routing.dart';
import '../../../design/driver_design.dart';
import '../../emergencies/presentation/sos_button.dart';
import '../../profile/presentation/profile_page.dart';
import '../../../tracking/data/driver_tracking_repository.dart';
import '../../../tracking/domain/driver_tracking_status.dart';
import '../../../tracking/presentation/driver_tracking_banner.dart';
import '../../trips/data/stop_order_repository.dart' show schoolStopId;
import '../../trips/data/trips_repository.dart';
import '../../trips/presentation/bloc/trips_bloc.dart';
import 'trip_detail_page.dart';

class DriverHomePage extends StatefulWidget {
  const DriverHomePage({
    super.key,
    required this.user,
    required this.onSignOut,
  });

  final AppUser user;
  final VoidCallback onSignOut;

  @override
  State<DriverHomePage> createState() => _DriverHomePageState();
}

class _DriverHomePageState extends State<DriverHomePage> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    // A tapped push notification (trip status change or emergency) always
    // means "look at your trips" — the only other tab is Profile.
    NotificationRouting.pendingTarget.addListener(_onNotificationTapped);
    _onNotificationTapped();
  }

  @override
  void dispose() {
    NotificationRouting.pendingTarget.removeListener(_onNotificationTapped);
    super.dispose();
  }

  void _onNotificationTapped() {
    if (NotificationRouting.pendingTarget.value == null) return;
    NotificationRouting.pendingTarget.value = null;
    setState(() => _index = 0);
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _TripsTab(user: widget.user),
      ProfilePage(user: widget.user, onSignOut: widget.onSignOut),
    ];

    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: NavigationBar(
        // Taller than the stock bar: these are the two targets a driver hits
        // most often, with gloves on, in a moving vehicle.
        height: 72,
        selectedIndex: _index,
        onDestinationSelected: (value) => setState(() => _index = value),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.directions_bus_outlined),
            selectedIcon: const Icon(Icons.directions_bus_filled),
            label: const S(
              'Trips',
              'الرحلات',
              fr: 'Trajets',
              es: 'Viajes',
            ).of(context),
          ),
          NavigationDestination(
            icon: const Icon(Icons.person_outline),
            selectedIcon: const Icon(Icons.person),
            label: const S(
              'Profile',
              'حسابي',
              fr: 'Profil',
              es: 'Perfil',
            ).of(context),
          ),
        ],
      ),
    );
  }
}

/// The driver's day, answered top-down in the order they actually ask:
/// *am I driving right now* (the "now" card), *what is next* (upcoming),
/// *what have I already done* (earlier).
///
/// The previous version of this screen was one flat, uniform list sorted by
/// priority — which meant a live trip and a finished one were the same
/// card, and "am I mid-route?" had to be answered by reading badges. The
/// live trip now gets its own full-width block with the run's progress on
/// it, and everything else is deliberately quieter.
class _TripsTab extends StatelessWidget {
  const _TripsTab({required this.user});

  final AppUser user;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) =>
          TripsBloc(TripsRepository(), DriverTrackingRepository())
            ..add(TripsStarted(schoolId: user.schoolId, driverId: user.uid)),
      child: Scaffold(
        // The one-tap SOS floats above the whole trip list rather than
        // living inside a card, so it stays reachable no matter how far the
        // driver has scrolled — the single control the spec calls for being
        // "always visible while a trip is running".
        //
        // Square and in the corner rather than a full-width pill across the
        // middle: a floating control covers whatever is under it at every
        // scroll position, and the pill was wide enough to bury a whole
        // trip card's action.
        floatingActionButton: BlocBuilder<TripsBloc, TripsState>(
          builder: (context, state) {
            final trip = _sosTargetTrip(state);
            if (trip == null) return const SizedBox.shrink();
            return SosButton(
              schoolId: user.schoolId,
              tripId: trip.id,
              compact: true,
            );
          },
        ),
        // No AppBar on this tab — the greeting *is* the header — so
        // nothing else establishes the top inset. Without this the
        // greeting rendered under the status bar on any device where a
        // fixed `AppSpacing.lg` top padding is shorter than the actual
        // status bar/notch height. `bottom: false`: the bottom inset is
        // already handled by the floating SOS button and the bottom
        // navigation bar below this Scaffold.
        body: SafeArea(
          bottom: false,
          child: BlocConsumer<TripsBloc, TripsState>(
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
                // TripOperationException (a raw Firestore or network error,
                // say) — those carry no typed identity to translate, so the
                // original text is all there is.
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
              // Only these two statuses can't be fixed by trying again —
              // both need a trip out to system settings, so their snackbar
              // gets a real next step instead of a message the driver has no
              // way to act on from inside the app.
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
            builder: (context, state) {
              final motion = DriverMotion.of(context);

              Widget child;
              if (state is TripsLoading || state is TripsInitial) {
                child = const Center(child: CircularProgressIndicator());
              } else if (state is TripsFailure) {
                child = ErrorStateView(message: state.message);
              } else {
                final snapshot = state is TripsLoaded ? state.snapshot : null;
                final entries = (snapshot?.docs ?? const [])
                    .map(_TripEntry.fromDoc)
                    .toList();

                if (entries.isEmpty) {
                  child = EmptyStateView(
                    icon: Icons.event_busy,
                    title: const S(
                      'No trips assigned yet',
                      'مفيش رحلات متعينة لسه',
                      fr: 'Aucun trajet assigné pour le moment',
                      es: 'Aún no tienes viajes asignados',
                    ).of(context),
                    message: const S(
                      'Your school administrator will assign a route before '
                          'your next trip.',
                      'أدمن مدرستك هيعيّنلك خط سير قبل رحلتك الجاية.',
                      fr:
                          'Votre administrateur scolaire assignera un '
                          'itinéraire avant votre prochain trajet.',
                      es:
                          'El administrador de tu escuela asignará una ruta '
                          'antes de tu próximo viaje.',
                    ).of(context),
                  );
                } else {
                  child = _TripsList(
                    schoolId: user.schoolId,
                    driverName: user.name,
                    entries: entries,
                    trackingStatus: state is TripsLoaded
                        ? state.trackingStatus
                        : DriverTrackingStatus.stopped,
                  );
                }
              }

              // A single, restrained crossfade between loading/content/error/
              // empty — never re-triggered by unrelated rebuilds since the key
              // only changes when the state's shape actually changes. See
              // design-system/MASTER.md §10; skipped entirely under reduced
              // motion per §10/§12.
              return AnimatedSwitcher(
                duration: motion(AppDurations.stateSwitch),
                child: KeyedSubtree(
                  key: ValueKey(state.runtimeType),
                  child: child,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// One trip plus the two counts the home screen shows without opening it.
///
/// `stopOrder`/`boardedStudents` are read straight off the document rather
/// than through [SchoolTrip], which deliberately doesn't carry them — the
/// home card only needs "how many, how many done", not the ids themselves.
class _TripEntry {
  const _TripEntry({
    required this.trip,
    required this.totalStudents,
    required this.boardedCount,
    required this.droppedOffCount,
  });

  factory _TripEntry.fromDoc(QueryDocumentSnapshotLike doc) {
    final data = doc.data();
    final trip = SchoolTrip.fromMap(doc.id, data);
    final stopOrder =
        (data['stopOrder'] as List?)?.whereType<String>() ?? const [];
    final students = stopOrder.where((id) => id != schoolStopId).length;
    return _TripEntry(
      trip: trip,
      totalStudents: students,
      boardedCount:
          (data['boardedStudents'] as List?)?.whereType<String>().length ?? 0,
      droppedOffCount:
          (data['droppedOffStudents'] as List?)?.whereType<String>().length ??
          0,
    );
  }

  final SchoolTrip trip;
  final int totalStudents;
  final int boardedCount;
  final int droppedOffCount;

  DriverUrgency get urgency => DriverUrgencyX.ofTrip(trip.status);

  /// How many children the driver still has to stop for on *this* leg.
  ///
  /// Counted against the action that leg is actually made of, not against
  /// drop-off in both directions: outbound, a child is dealt with the
  /// moment they board — everyone gets off together at the school gate — so
  /// counting them as outstanding until then showed "8 left" on an
  /// eight-child run where one was already aboard. On the return leg the
  /// reverse holds: everyone boards at the school and the remaining work is
  /// the hand-over at each door.
  ///
  /// The school itself is never counted; [totalStudents] is built from the
  /// stop order with the school sentinel already removed.
  int get remaining {
    final done = trip.direction == TripDirection.returnTrip
        ? droppedOffCount
        : boardedCount;
    return (totalStudents - done).clamp(0, totalStudents);
  }
}

/// Minimal structural type so [_TripEntry.fromDoc] doesn't need to import
/// cloud_firestore here — the bloc already hands these in.
typedef QueryDocumentSnapshotLike = dynamic;

class _TripsList extends StatelessWidget {
  const _TripsList({
    required this.schoolId,
    required this.driverName,
    required this.entries,
    required this.trackingStatus,
  });

  final String schoolId;
  final String driverName;
  final List<_TripEntry> entries;
  final DriverTrackingStatus trackingStatus;

  @override
  Widget build(BuildContext context) {
    final live =
        entries
            .where(
              (e) =>
                  e.urgency == DriverUrgency.critical ||
                  e.urgency == DriverUrgency.live,
            )
            .toList()
          ..sort((a, b) => a.urgency.index.compareTo(b.urgency.index));
    final upcoming = entries
        .where((e) => e.urgency == DriverUrgency.upcoming)
        .toList();
    final settled = entries
        .where((e) => e.urgency == DriverUrgency.settled)
        .toList();

    return ListView(
      key: const PageStorageKey('trips-list'),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        // Room for the floating SOS so it never covers the last card.
        AppSpacing.xl6 + AppSpacing.xl2,
      ),
      children: [
        _DayHeader(
          driverName: driverName,
          hasLiveTrip: live.isNotEmpty,
          trackingStatus: trackingStatus,
        ),
        const SizedBox(height: AppSpacing.lg),
        if (live.isNotEmpty) ...[
          for (final entry in live) ...[
            _NowCard(schoolId: schoolId, entry: entry),
            const SizedBox(height: AppSpacing.md),
          ],
        ],
        if (upcoming.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          DriverSection(
            title: const S(
              'Coming up',
              'الجاي',
              fr: 'À venir',
              es: 'Próximos',
            ).of(context),
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final entry in upcoming) ...[
            _TripCard(schoolId: schoolId, entry: entry),
            const SizedBox(height: AppSpacing.sm),
          ],
        ],
        if (settled.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          DriverSection(
            title: const S(
              'Finished',
              'اللي خلص',
              fr: 'Terminés',
              es: 'Finalizados',
            ).of(context),
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final entry in settled) ...[
            _TripCard(schoolId: schoolId, entry: entry),
            const SizedBox(height: AppSpacing.sm),
          ],
        ],
      ],
    );
  }
}

/// Greeting plus the one piece of always-on status a driver wants before
/// they look at anything else: is the app actually tracking me right now.
class _DayHeader extends StatelessWidget {
  const _DayHeader({
    required this.driverName,
    required this.hasLiveTrip,
    required this.trackingStatus,
  });

  final String driverName;
  final bool hasLiveTrip;
  final DriverTrackingStatus trackingStatus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          S(
            'Hello, $driverName',
            'أهلاً $driverName',
            fr: 'Bonjour, $driverName',
            es: 'Hola, $driverName',
          ).of(context),
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Row(
          children: [
            Expanded(
              child: Text(
                hasLiveTrip
                    ? const S(
                        'You have a trip running.',
                        'عندك رحلة شغالة دلوقتي.',
                        fr: 'Vous avez un trajet en cours.',
                        es: 'Tienes un viaje en curso.',
                      ).of(context)
                    : const S(
                        'No trip running right now.',
                        'مفيش رحلة شغالة دلوقتي.',
                        fr: 'Aucun trajet en cours.',
                        es: 'Ningún viaje en curso.',
                      ).of(context),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
            ),
            if (hasLiveTrip) _TrackingDot(status: trackingStatus),
          ],
        ),
      ],
    );
  }
}

/// GPS health as a small, permanent dot rather than only as a snackbar that
/// has already disappeared by the time the driver wonders about it.
class _TrackingDot extends StatelessWidget {
  const _TrackingDot({required this.status});

  final DriverTrackingStatus status;

  // Colour alone never carries this: the glyph changes too (fixed vs off),
  // because a colour-only signal fails both a colour-blind driver and a
  // screen in direct sunlight.
  @override
  Widget build(BuildContext context) {
    final healthy =
        status == DriverTrackingStatus.tracking ||
        status == DriverTrackingStatus.recovered;
    final starting = status == DriverTrackingStatus.starting;
    final tone = healthy
        ? StatusTone.success
        : starting
        ? StatusTone.warning
        : StatusTone.error;

    return DriverStatusPill(
      tone: tone,
      icon: healthy ? Icons.gps_fixed_rounded : Icons.gps_off_rounded,
      label: healthy
          ? const S(
              'GPS on',
              'التتبع شغال',
              fr: 'GPS actif',
              es: 'GPS activo',
            ).of(context)
          : starting
          ? const S(
              'GPS starting',
              'التتبع بيشتغل',
              fr: 'GPS en cours',
              es: 'GPS iniciando',
            ).of(context)
          : const S(
              'GPS problem',
              'مشكلة في التتبع',
              fr: 'Problème GPS',
              es: 'Problema de GPS',
            ).of(context),
    );
  }
}

/// The trip the driver is operating right now — the screen's centre of
/// gravity. Everything a mid-route driver asks without opening the trip is
/// on this one card: which route, which direction, what state it is in, how
/// far through the run they are, and how many children are still to be
/// accounted for.
class _NowCard extends StatelessWidget {
  const _NowCard({required this.schoolId, required this.entry});

  final String schoolId;
  final _TripEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final trip = entry.trip;
    final urgency = entry.urgency;
    final accent = urgency.color(colors);
    final isEmergency = trip.status == TripStatus.emergency;

    return DriverSurface(
      accent: accent,
      elevated: true,
      padding: const EdgeInsets.all(AppSpacing.lg),
      onTap: () => _openTrip(context, schoolId, trip),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              DriverIconTile(
                icon: isEmergency
                    ? Icons.warning_amber_rounded
                    : Icons.directions_bus_filled_rounded,
                color: accent,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _routeLabel(context, trip),
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      _directionLabel(context, trip),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              DriverStatusPill(
                label: tripStatusLabel(trip.status, context),
                tone: tripStatusTone(trip.status),
              ),
            ],
          ),
          if (entry.totalStudents > 0) ...[
            const SizedBox(height: AppSpacing.lg),
            DriverProgressTrack(
              completed: entry.droppedOffCount,
              total: entry.totalStudents,
              tone: accent,
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: DriverMetric(
                    value: entry.boardedCount,
                    total: entry.totalStudents,
                    icon: Icons.groups_rounded,
                    tone: colors.success,
                    label: const S(
                      'On board',
                      'ركبوا',
                      fr: 'À bord',
                      es: 'A bordo',
                    ).of(context),
                  ),
                ),
                Expanded(
                  child: DriverMetric(
                    value: entry.droppedOffCount,
                    icon: Icons.how_to_reg_rounded,
                    tone: colors.info,
                    label: const S(
                      'Handed over',
                      'تم تسليمهم',
                      fr: 'Remis',
                      es: 'Entregados',
                    ).of(context),
                  ),
                ),
                Expanded(
                  child: DriverMetric(
                    value: entry.remaining,
                    icon: Icons.pending_actions_rounded,
                    tone: colors.warning,
                    label: const S(
                      'Still to do',
                      'فاضل',
                      fr: 'Restants',
                      es: 'Pendientes',
                    ).of(context),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          DriverPrimaryAction(
            label: const S(
              'Open trip',
              'افتح الرحلة',
              fr: 'Ouvrir le trajet',
              es: 'Abrir viaje',
            ).of(context),
            icon: Icons.map_rounded,
            tone: isEmergency ? colors.emergency : null,
            onPressed: () => _openTrip(context, schoolId, trip),
          ),
        ],
      ),
    );
  }
}

/// A trip that isn't running: compact, quiet, one tap to open. Everything
/// the old uniform card showed, at a weight that keeps it from competing
/// with the live trip above it.
class _TripCard extends StatelessWidget {
  const _TripCard({required this.schoolId, required this.entry});

  final String schoolId;
  final _TripEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final trip = entry.trip;
    final settled = entry.urgency == DriverUrgency.settled;
    final accent = entry.urgency.color(colors);

    return DriverSurface(
      onTap: () => _openTrip(context, schoolId, trip),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        children: [
          DriverIconTile(
            icon: settled ? Icons.check_rounded : Icons.directions_bus_rounded,
            color: accent,
            size: 44,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _routeLabel(context, trip),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: settled ? colors.textSecondary : colors.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(
                      _directionLabel(context, trip),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '  ·  ',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        DateFormat.jm().format(trip.scheduledAt),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          // Note 26: a scheduled trip whose start time has passed (beyond
          // the 10-minute grace) is late — the same shared rule the admin
          // and the detail page use.
          if (isTripLikelyDelayed(
            status: trip.status,
            scheduledAt: trip.scheduledAt,
          ))
            DriverStatusPill(
              label: const S(
                'Late',
                'متأخرة',
                fr: 'En retard',
                es: 'Atrasado',
              ).of(context),
              tone: StatusTone.warning,
              compact: true,
            ),
          DriverStatusPill(
            label: tripStatusLabel(trip.status, context),
            tone: tripStatusTone(trip.status),
            compact: true,
          ),
          Transform.flip(
            flipX: Directionality.of(context) == TextDirection.rtl,
            child: Icon(Icons.chevron_right_rounded, color: colors.textMuted),
          ),
        ],
      ),
    );
  }
}

String _routeLabel(BuildContext context, SchoolTrip trip) =>
    trip.routeName.isEmpty
    ? S(
        'Route ${trip.routeId}',
        'خط سير ${trip.routeId}',
        fr: 'Route ${trip.routeId}',
        es: 'Ruta ${trip.routeId}',
      ).of(context)
    : trip.routeName;

String _directionLabel(BuildContext context, SchoolTrip trip) =>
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
      ).of(context);

/// TripDetailPage is reached via Navigator.push, which puts it on a
/// brand-new route — outside the `BlocProvider<TripsBloc>` that only wraps
/// _TripsTab's own Scaffold. Grabbing the bloc here (still inside that
/// scope) and re-providing the exact same instance to the pushed route is
/// what lets the detail page's action buttons dispatch to it; without this,
/// every one of them throws ProviderNotFoundException the moment the page
/// opens.
void _openTrip(BuildContext context, String schoolId, SchoolTrip trip) {
  final bloc = context.read<TripsBloc>();
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => BlocProvider.value(
        value: bloc,
        child: TripDetailPage(schoolId: schoolId, trip: trip),
      ),
    ),
  );
}

/// The trip a one-tap SOS would be raised against: a trip that's currently
/// running (`active`) or temporarily stopped (`paused`) — exactly the two
/// statuses `TripStatus.canTransitionTo(emergency)` allows, so the button
/// is never offered when raising one would be rejected. A trip already in
/// `emergency` is excluded too: its card already carries the resolve
/// banner, and a second SOS on it would be refused by
/// EmergenciesRepository as a duplicate.
SchoolTrip? _sosTargetTrip(TripsState state) {
  if (state is! TripsLoaded) return null;
  for (final doc in state.snapshot.docs) {
    final trip = SchoolTrip.fromMap(doc.id, doc.data());
    if (trip.status == TripStatus.active || trip.status == TripStatus.paused) {
      return trip;
    }
  }
  return null;
}
