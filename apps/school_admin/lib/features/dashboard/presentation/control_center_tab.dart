import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:school_shared/school_shared.dart';

import '../../analytics/presentation/analytics_tab.dart';
import '../../audit/presentation/audit_trail_page.dart';
import '../../buses/data/buses_repository.dart';
import '../../common/presentation/domain_labels.dart';
import '../../dashboard/domain/operations_snapshot.dart';
import '../../deviations/data/deviations_repository.dart';
import '../../drivers/data/drivers_repository.dart';
import '../../emergencies/data/emergencies_repository.dart';
import '../../incidents/data/incidents_repository.dart';
import '../../ops/data/ops_tracking_repository.dart';
import '../../parents/data/parents_repository.dart';
import '../../search/presentation/global_search_page.dart';
import '../../students/data/students_repository.dart';
import '../../trips/data/trips_repository.dart';
import '../../../widgets/async_error_view.dart';

/// Where an alert in the feed sends the admin when tapped. Tab jumps go
/// through the same index-based mechanism `NotificationRouting` already
/// uses in admin_home_page.dart, rather than a second navigation concept.
enum DashboardJumpTarget { liveOps, incidents, deviations, people, operations }

/// The operations control centre: live fleet, student and route counts
/// across the top, a single ranked alert feed underneath, and the existing
/// analytics charts below that.
///
/// Every number here is counted from data the app already writes. Where a
/// figure genuinely can't be derived it shows "—" rather than a zero that
/// would read as "nothing wrong".
class ControlCenterTab extends StatelessWidget {
  const ControlCenterTab({
    super.key,
    required this.user,
    required this.onJump,
    this.readOnly = false,
  });

  final AppUser user;

  /// Switches the host page to the tab that owns the tapped alert.
  final void Function(DashboardJumpTarget target) onJump;

  /// Staff see the same read-only picture with no management shortcuts.
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final schoolId = user.schoolId;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          readOnly
              ? const S(
                  'Today',
                  'النهارده',
                  fr: "Aujourd'hui",
                  es: 'Hoy',
                ).of(context)
              : const S(
                  'Control centre',
                  'مركز التحكم',
                  fr: 'Centre de contrôle',
                  es: 'Centro de control',
                ).of(context),
        ),
        actions: [
          if (!readOnly)
            IconButton(
              tooltip: const S(
                'Audit trail',
                'سجل التدقيق',
                fr: "Journal d'audit",
                es: 'Registro de auditoría',
              ).of(context),
              icon: const Icon(Icons.receipt_long_outlined),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => AuditTrailPage(schoolId: schoolId),
                ),
              ),
            ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1400),
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(
                    AppSpacing.xl,
                    AppSpacing.lg,
                    AppSpacing.xl,
                    0,
                  ),
                  child: SectionHeader(
                    title: S(
                      'Welcome back, ${user.name}',
                      'أهلاً بيك تاني، ${user.name}',
                      fr: 'Bon retour, ${user.name}',
                      es: 'Bienvenido de nuevo, ${user.name}',
                    ).of(context),
                    subtitle: const S(
                      "Here's a snapshot of your school today.",
                      'لمحة سريعة عن مدرستك النهارده.',
                      fr: "Voici un aperçu de votre école aujourd'hui.",
                      es: 'Aquí tiene un resumen de su escuela hoy.',
                    ).of(context),
                  ),
                ),
              ),
            ),
          ),
          if (!readOnly)
            SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1400),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.lg,
                      AppSpacing.lg,
                      0,
                    ),
                    child: _QuickActionsRow(schoolId: schoolId, onJump: onJump),
                  ),
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1400),
                child: _LiveOperationsSection(
                  schoolId: schoolId,
                  onJump: onJump,
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1400),
                child: AnalyticsTab(schoolId: schoolId),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Feature: dashboard quick actions. Compact, real-data shortcuts to the
/// screens an admin reaches for most — never fake counts, and the pending-
/// requests badge is the exact same "awaiting approval" set the People
/// tab's own PendingApprovalCard rows show, just counted here for the
/// dashboard.
class _QuickActionsRow extends StatelessWidget {
  const _QuickActionsRow({required this.schoolId, required this.onJump});

  final String schoolId;
  final void Function(DashboardJumpTarget target) onJump;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          title: const S(
            'Quick actions',
            'إجراءات سريعة',
            fr: 'Actions rapides',
            es: 'Acciones rápidas',
          ).of(context),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            _QuickActionChip(
              icon: Icons.search,
              label: const S(
                'Search',
                'بحث',
                fr: 'Rechercher',
                es: 'Buscar',
              ).of(context),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => GlobalSearchPage(schoolId: schoolId),
                ),
              ),
            ),
            _QuickActionChip(
              icon: Icons.map_outlined,
              label: const S(
                'Live map',
                'الخريطة المباشرة',
                fr: 'Carte en direct',
                es: 'Mapa en vivo',
              ).of(context),
              onTap: () => onJump(DashboardJumpTarget.liveOps),
            ),
            _PendingRequestsChip(schoolId: schoolId, onJump: onJump),
            _QuickActionChip(
              icon: Icons.groups_outlined,
              label: const S(
                'Add student / driver / parent',
                'إضافة طالب / سائق / ولي أمر',
                fr: 'Ajouter élève / chauffeur / parent',
                es: 'Agregar estudiante / conductor / padre',
              ).of(context),
              onTap: () => onJump(DashboardJumpTarget.people),
            ),
            _QuickActionChip(
              icon: Icons.directions_bus_outlined,
              label: const S(
                'Add bus / route',
                'إضافة أتوبيس / خط',
                fr: 'Ajouter bus / itinéraire',
                es: 'Agregar autobús / ruta',
              ).of(context),
              onTap: () => onJump(DashboardJumpTarget.operations),
            ),
          ],
        ),
      ],
    );
  }
}

class _QuickActionChip extends StatelessWidget {
  const _QuickActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.badge,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final int? badge;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.pill),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: colors.textSecondary),
              const SizedBox(width: AppSpacing.sm),
              Text(label, style: Theme.of(context).textTheme.labelLarge),
              if (badge != null && badge! > 0) ...[
                const SizedBox(width: AppSpacing.sm),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colors.warning,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$badge',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Real pending count — every student awaiting approval plus every driver/
/// parent with `status == 'pending'`, from the same repositories (and the
/// same 200-row ceiling) the People tab's own lists already use.
class _PendingRequestsChip extends StatelessWidget {
  const _PendingRequestsChip({required this.schoolId, required this.onJump});

  final String schoolId;
  final void Function(DashboardJumpTarget target) onJump;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: StudentsRepository().watchStudents(schoolId, limit: 300),
      builder: (context, studentsSnapshot) {
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: DriversRepository().watchDrivers(schoolId, limit: 200),
          builder: (context, driversSnapshot) {
            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: ParentsRepository().watchParents(schoolId, limit: 200),
              builder: (context, parentsSnapshot) {
                final pendingStudents =
                    (studentsSnapshot.data?.docs ?? const [])
                        .where((doc) => doc.data()['approved'] == false)
                        .length;
                final pendingDrivers = (driversSnapshot.data?.docs ?? const [])
                    .where((doc) => doc.data()['status'] == 'pending')
                    .length;
                final pendingParents = (parentsSnapshot.data?.docs ?? const [])
                    .where((doc) => doc.data()['status'] == 'pending')
                    .length;
                final total = pendingStudents + pendingDrivers + pendingParents;

                return _QuickActionChip(
                  icon: Icons.pending_actions_outlined,
                  label: const S(
                    'Pending requests',
                    'الطلبات المعلّقة',
                    fr: 'Demandes en attente',
                    es: 'Solicitudes pendientes',
                  ).of(context),
                  badge: total,
                  onTap: () => onJump(DashboardJumpTarget.people),
                );
              },
            );
          },
        );
      },
    );
  }
}

/// The live counts + alert feed. One place, so the numbers and the alerts
/// are always computed from the same snapshot of the same streams.
///
/// Stateful only because "Buses on the road" needs live broadcast proof
/// (note 13): the set of trip ids currently broadcasting lives here, fed
/// by one RTDB subscriber per active/paused trip, and a fix arriving or
/// going away rebuilds the counts.
class _LiveOperationsSection extends StatefulWidget {
  const _LiveOperationsSection({required this.schoolId, required this.onJump});

  final String schoolId;
  final void Function(DashboardJumpTarget target) onJump;

  @override
  State<_LiveOperationsSection> createState() => _LiveOperationsSectionState();
}

class _LiveOperationsSectionState extends State<_LiveOperationsSection> {
  /// Trip ids with a live RTDB position right now. A trip enters this set
  /// when its subscriber first sees latitude/longitude on the node, and
  /// leaves it when the node goes away or the subscriber unmounts.
  final Set<String> _broadcastingTripIds = {};

  void _onBroadcastChanged(String tripId, bool isBroadcasting) {
    final changed = isBroadcasting
        ? _broadcastingTripIds.add(tripId)
        : _broadcastingTripIds.remove(tripId);
    if (changed) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: TripsRepository().watchTrips(widget.schoolId),
      builder: (context, tripsSnapshot) {
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: StudentsRepository().watchStudents(
            widget.schoolId,
            limit: 300,
          ),
          builder: (context, studentsSnapshot) {
            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: BusesRepository().watchBuses(widget.schoolId),
              builder: (context, busesSnapshot) {
                if (tripsSnapshot.hasError ||
                    studentsSnapshot.hasError ||
                    busesSnapshot.hasError) {
                  return const Padding(
                    padding: EdgeInsets.all(AppSpacing.lg),
                    child: AsyncErrorView(),
                  );
                }
                if (!tripsSnapshot.hasData) {
                  return const Padding(
                    padding: EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      children: [
                        AppSkeletonListTile(),
                        AppSkeletonListTile(),
                        AppSkeletonListTile(),
                      ],
                    ),
                  );
                }

                final trips = tripsSnapshot.data!.docs
                    .map((doc) => SchoolTrip.fromMap(doc.id, doc.data()))
                    .toList();
                final tripDocs = {
                  for (final doc in tripsSnapshot.data!.docs)
                    doc.id: doc.data(),
                };
                final students = (studentsSnapshot.data?.docs ?? const [])
                    .map((doc) => Student.fromMap(doc.id, doc.data()))
                    .toList();
                final buses = (busesSnapshot.data?.docs ?? const [])
                    .map((doc) => SchoolBus.fromMap(doc.id, doc.data()))
                    .toList();

                final snapshot = OperationsSnapshot.from(
                  trips: trips,
                  tripDocs: tripDocs,
                  students: students,
                  buses: buses,
                  broadcastingTripIds: _broadcastingTripIds,
                );

                // One broadcast subscriber per trip that could count as
                // on the road. The snapshot's own today-filter decides
                // what counts; a stale active trip from another day just
                // holds a harmless extra subscription.
                final broadcastWatchIds = trips
                    .where(
                      (trip) =>
                          trip.status == TripStatus.active ||
                          trip.status == TripStatus.paused,
                    )
                    .map((trip) => trip.id)
                    .toList();

                return Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.lg,
                    AppSpacing.lg,
                    0,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final tripId in broadcastWatchIds)
                        _TripBroadcastSubscriber(
                          schoolId: widget.schoolId,
                          tripId: tripId,
                          onBroadcastChanged: _onBroadcastChanged,
                        ),
                      _FleetCounts(snapshot: snapshot),
                      const SizedBox(height: AppSpacing.xl2),
                      _StudentCounts(snapshot: snapshot),
                      const SizedBox(height: AppSpacing.xl2),
                      _AlertFeed(
                        schoolId: widget.schoolId,
                        onJump: widget.onJump,
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

/// Watches one trip's RTDB live-position node and reports whether the bus
/// is broadcasting at all — latitude/longitude present means yes, anything
/// else (no node, node without coordinates) means no. The same node the
/// live-ops map reads for its markers; this subscriber only cares that it
/// exists, so the control centre's "Buses on the road" count (note 13)
/// never credits a trip that isn't sending its location.
class _TripBroadcastSubscriber extends StatefulWidget {
  const _TripBroadcastSubscriber({
    required this.schoolId,
    required this.tripId,
    required this.onBroadcastChanged,
  });

  final String schoolId;
  final String tripId;
  final void Function(String tripId, bool isBroadcasting) onBroadcastChanged;

  @override
  State<_TripBroadcastSubscriber> createState() =>
      _TripBroadcastSubscriberState();
}

class _TripBroadcastSubscriberState extends State<_TripBroadcastSubscriber> {
  @override
  void dispose() {
    widget.onBroadcastChanged(widget.tripId, false);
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
        var isBroadcasting = false;
        if (raw is Map) {
          final data = Map<Object?, Object?>.from(raw);
          isBroadcasting =
              (data['latitude'] as num?) != null &&
              (data['longitude'] as num?) != null;
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            widget.onBroadcastChanged(widget.tripId, isBroadcasting);
          }
        });
        return const SizedBox.shrink();
      },
    );
  }
}

class _FleetCounts extends StatelessWidget {
  const _FleetCounts({required this.snapshot});

  final OperationsSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    final cards = [
      MetricStatCard(
        icon: Icons.directions_bus_filled,
        tone: colors.info,
        label: const S(
          'Buses on the road',
          'أتوبيسات على الطريق',
          fr: 'Bus en circulation',
          es: 'Autobuses en la carretera',
        ).of(context),
        value: '${snapshot.busesOnRoad}',
      ),
      MetricStatCard(
        icon: Icons.warning_amber_rounded,
        tone: snapshot.busesInEmergency > 0 ? colors.emergency : colors.success,
        label: const S(
          'In emergency',
          'في حالة طوارئ',
          fr: 'En urgence',
          es: 'En emergencia',
        ).of(context),
        value: '${snapshot.busesInEmergency}',
      ),
      MetricStatCard(
        icon: Icons.running_with_errors_outlined,
        tone: snapshot.likelyDelayed > 0 ? colors.warning : colors.success,
        label: const S(
          'Likely delayed (heuristic)',
          'غالباً متأخرة (تقديري)',
          fr: 'Probablement en retard (estimation)',
          es: 'Probablemente retrasado (estimado)',
        ).of(context),
        value: '${snapshot.likelyDelayed}',
      ),
      MetricStatCard(
        icon: Icons.schedule_outlined,
        label: const S(
          'Not started yet',
          'لسه مبدأتش',
          fr: 'Pas encore commencé',
          es: 'Aún no iniciado',
        ).of(context),
        value: '${snapshot.notStarted}',
      ),
      MetricStatCard(
        icon: Icons.task_alt,
        tone: colors.success,
        label: const S(
          'Completed today',
          'اكتملت النهارده',
          fr: "Terminé aujourd'hui",
          es: 'Completado hoy',
        ).of(context),
        value: '${snapshot.completedToday}',
      ),
      MetricStatCard(
        icon: Icons.timelapse,
        tone: colors.info,
        label: const S(
          'On-time rate today',
          'الالتزام بالمعاد النهارده',
          fr: "Taux de ponctualité aujourd'hui",
          es: 'Tasa de puntualidad de hoy',
        ).of(context),
        value: snapshot.onTimeRate == null
            ? '—'
            : '${(snapshot.onTimeRate! * 100).round()}%',
      ),
      MetricStatCard(
        icon: Icons.fact_check_outlined,
        tone: snapshot.busesWithExpiringDocs > 0
            ? colors.warning
            : colors.success,
        label: const S(
          'Vehicles with expiring docs',
          'مركبات أوراقها قربت تنتهي',
          fr: 'Véhicules aux documents expirant bientôt',
          es: 'Vehículos con documentos por vencer',
        ).of(context),
        value: '${snapshot.busesWithExpiringDocs}',
      ),
      MetricStatCard(
        icon: Icons.garage_outlined,
        label: const S(
          'Active fleet',
          'الأسطول النشط',
          fr: 'Flotte active',
          es: 'Flota activa',
        ).of(context),
        value: '${snapshot.activeBuses} / ${snapshot.totalBuses}',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: const S(
            'Fleet right now',
            'الأسطول دلوقتي',
            fr: 'Flotte en ce moment',
            es: 'Flota en este momento',
          ).of(context),
        ),
        _StatGrid(cards: cards),
      ],
    );
  }
}

class _StudentCounts extends StatelessWidget {
  const _StudentCounts({required this.snapshot});

  final OperationsSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    final cards = [
      MetricStatCard(
        icon: Icons.groups,
        label: const S(
          'Expected today',
          'المتوقعين النهارده',
          fr: "Attendus aujourd'hui",
          es: 'Esperados hoy',
        ).of(context),
        value: '${snapshot.expectedStudents}',
      ),
      MetricStatCard(
        icon: Icons.how_to_reg,
        tone: colors.success,
        label: const S(
          'Boarded',
          'ركبوا',
          fr: 'Montés',
          es: 'Abordaron',
        ).of(context),
        value: '${snapshot.boardedStudents}',
      ),
      MetricStatCard(
        icon: Icons.logout,
        tone: colors.info,
        label: const S(
          'Dropped off',
          'نزلوا',
          fr: 'Déposés',
          es: 'Bajados',
        ).of(context),
        value: '${snapshot.droppedOffStudents}',
      ),
      MetricStatCard(
        icon: Icons.hourglass_bottom,
        tone: colors.warning,
        label: const S(
          'Still pending',
          'لسه في الانتظار',
          fr: 'Toujours en attente',
          es: 'Aún pendiente',
        ).of(context),
        value: '${snapshot.pendingStudents}',
      ),
      MetricStatCard(
        icon: Icons.event_busy,
        tone: colors.textMuted,
        label: const S(
          'Absent today',
          'غايبين النهارده',
          fr: "Absent aujourd'hui",
          es: 'Ausente hoy',
        ).of(context),
        value: '${snapshot.absentStudents}',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: const S(
            'Students today',
            'الطلاب النهارده',
            fr: "Élèves aujourd'hui",
            es: 'Estudiantes hoy',
          ).of(context),
          subtitle: const S(
            'Counted from today’s trips’ own boarding records.',
            'محسوبة من سجلات ركوب رحلات النهارده نفسها.',
            fr:
                "Comptabilisé à partir des registres d'embarquement des "
                "trajets d'aujourd'hui.",
            es:
                'Contado a partir de los registros de abordaje de los '
                'viajes de hoy.',
          ).of(context),
        ),
        _StatGrid(cards: cards),
      ],
    );
  }
}

class _StatGrid extends StatelessWidget {
  const _StatGrid({required this.cards});

  final List<Widget> cards;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = AppSpacing.md;
        final columns = constraints.maxWidth >= 1080
            ? 4
            : constraints.maxWidth >= 720
            ? 3
            : 2;
        final cardWidth =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final card in cards) SizedBox(width: cardWidth, child: card),
          ],
        );
      },
    );
  }
}

/// One ranked feed of everything currently demanding attention: active
/// emergencies first, then live deviations, then open incidents. Each row
/// jumps to the surface that owns it.
class _AlertFeed extends StatelessWidget {
  const _AlertFeed({required this.schoolId, required this.onJump});

  final String schoolId;
  final void Function(DashboardJumpTarget target) onJump;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: EmergenciesRepository().watchActiveEmergencies(schoolId),
      builder: (context, emergenciesSnapshot) {
        return StreamBuilder<List<SchoolIncident>>(
          stream: IncidentsRepository().watchOpenIncidents(schoolId),
          builder: (context, incidentsSnapshot) {
            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: DeviationsRepository().watchDeviationHistory(
                schoolId,
                limit: 50,
              ),
              builder: (context, deviationsSnapshot) {
                final emergencies = (emergenciesSnapshot.data?.docs ?? const [])
                    .map((doc) => SchoolEmergency.fromMap(doc.id, doc.data()))
                    .toList();
                final incidents = incidentsSnapshot.data ?? const [];
                // Recent closed deviation episodes — the *live* ones are
                // surfaced on the map itself (which subscribes per trip);
                // here the feed shows what happened recently so a pattern
                // is visible from the dashboard.
                final now = DateTime.now();
                final recentDeviations =
                    (deviationsSnapshot.data?.docs ?? const [])
                        .map(
                          (doc) => DeviationRecord.fromMap(doc.id, doc.data()),
                        )
                        .where(
                          (record) =>
                              now.difference(record.startedAt) <
                              const Duration(hours: 24),
                        )
                        .toList();

                final hasAny =
                    emergencies.isNotEmpty ||
                    incidents.isNotEmpty ||
                    recentDeviations.isNotEmpty;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SectionHeader(
                      title: const S(
                        'Alerts',
                        'التنبيهات',
                        fr: 'Alertes',
                        es: 'Alertas',
                      ).of(context),
                      subtitle: hasAny
                          ? const S(
                              'Tap an alert to open it.',
                              'دوس على التنبيه عشان تفتحه.',
                              fr: "Appuyez sur une alerte pour l'ouvrir.",
                              es: 'Toque una alerta para abrirla.',
                            ).of(context)
                          : null,
                    ),
                    if (!hasAny)
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.xl),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(AppRadius.lg),
                          border: Border.all(color: colors.border),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.check_circle_outline,
                              color: colors.success,
                            ),
                            const SizedBox(width: AppSpacing.md),
                            Expanded(
                              child: Text(
                                const S(
                                  'Nothing needs attention right now.',
                                  'مفيش حاجة محتاجة انتباه دلوقتي.',
                                  fr: "Rien ne nécessite d'attention pour le moment.",
                                  es: 'Nada requiere atención en este momento.',
                                ).of(context),
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(color: colors.textSecondary),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      Container(
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(AppRadius.lg),
                          border: Border.all(color: colors.border),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            for (final emergency in emergencies)
                              _AlertRow(
                                icon: Icons.sos_outlined,
                                tone: StatusTone.emergency,
                                title: emergencyTypeLabel(
                                  emergency.type,
                                  context,
                                ),
                                subtitle: S(
                                  'SOS raised at '
                                      '${DateFormat.jm().format(emergency.createdAt)}'
                                      '${emergency.driverNote == null ? '' : ' · ${emergency.driverNote}'}',
                                  'استغاثة الساعة '
                                      '${DateFormat.jm().format(emergency.createdAt)}'
                                      '${emergency.driverNote == null ? '' : ' · ${emergency.driverNote}'}',
                                  fr:
                                      'SOS déclenché à '
                                      '${DateFormat.jm().format(emergency.createdAt)}'
                                      '${emergency.driverNote == null ? '' : ' · ${emergency.driverNote}'}',
                                  es:
                                      'SOS activado a las '
                                      '${DateFormat.jm().format(emergency.createdAt)}'
                                      '${emergency.driverNote == null ? '' : ' · ${emergency.driverNote}'}',
                                ).of(context),
                                onTap: () =>
                                    onJump(DashboardJumpTarget.liveOps),
                              ),
                            for (final incident in incidents)
                              _AlertRow(
                                icon: incidentTypeIcon(incident.type),
                                tone: incidentStatusTone(incident.status),
                                title: incidentTypeLabel(
                                  incident.type,
                                  context,
                                ),
                                subtitle: S(
                                  '${incidentStatusLabel(incident.status, context)}'
                                      ' · '
                                      '${DateFormat.MMMd().add_jm().format(incident.createdAt)}',
                                  '${incidentStatusLabel(incident.status, context)}'
                                      ' · '
                                      '${DateFormat.MMMd().add_jm().format(incident.createdAt)}',
                                  fr:
                                      '${incidentStatusLabel(incident.status, context)}'
                                      ' · '
                                      '${DateFormat.MMMd().add_jm().format(incident.createdAt)}',
                                  es:
                                      '${incidentStatusLabel(incident.status, context)}'
                                      ' · '
                                      '${DateFormat.MMMd().add_jm().format(incident.createdAt)}',
                                ).of(context),
                                onTap: () =>
                                    onJump(DashboardJumpTarget.incidents),
                              ),
                            for (final deviation in recentDeviations)
                              _AlertRow(
                                icon: Icons.alt_route,
                                tone: StatusTone.warning,
                                title: const S(
                                  'Route deviation',
                                  'خروج عن المسار',
                                  fr: "Écart d'itinéraire",
                                  es: 'Desviación de ruta',
                                ).of(context),
                                subtitle: S(
                                  'Up to ${deviation.maxDeviationMeters.round()} m '
                                      'off path · '
                                      '${DateFormat.MMMd().add_jm().format(deviation.startedAt)}',
                                  'لحد ${deviation.maxDeviationMeters.round()} متر '
                                      'عن المسار · '
                                      '${DateFormat.MMMd().add_jm().format(deviation.startedAt)}',
                                  fr:
                                      "Jusqu'à ${deviation.maxDeviationMeters.round()} m "
                                      "hors trajet · "
                                      '${DateFormat.MMMd().add_jm().format(deviation.startedAt)}',
                                  es:
                                      'Hasta ${deviation.maxDeviationMeters.round()} m '
                                      'fuera de ruta · '
                                      '${DateFormat.MMMd().add_jm().format(deviation.startedAt)}',
                                ).of(context),
                                onTap: () =>
                                    onJump(DashboardJumpTarget.deviations),
                              ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }
}

class _AlertRow extends StatelessWidget {
  const _AlertRow({
    required this.icon,
    required this.tone,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final StatusTone tone;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final accent = toneColor(colors, tone);

    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.border)),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: Icon(icon, size: 18, color: accent),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.textSecondary),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: colors.textMuted),
          ],
        ),
      ),
    );
  }
}
