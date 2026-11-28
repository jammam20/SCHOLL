import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:school_shared/school_shared.dart';

import '../../students/data/students_repository.dart';
import '../data/trips_repository.dart';
import '../domain/trip_student_order.dart';
import 'trip_reassignment_dialog.dart';

/// One trip's detail page (27 November test, note 22).
///
/// The trips tab's cards were plain containers — the only way into a trip
/// was the clock icon, which opened change history and nothing else. An
/// admin who wanted to know who was on board, or whether the trip had
/// actually started, had nowhere to look. This page is that place: the
/// trip's own facts (route, status, bus, driver, times), every student on
/// the route with their boarded/dropped state, and the change history.
///
/// The student states read from the trip document's own
/// `stopOrder`/`boardedStudents`/`droppedOffStudents` arrays — the same
/// arrays the driver's stop-order view writes — so the admin can never see
/// a different answer from the driver's screen.
class TripDetailPage extends StatelessWidget {
  const TripDetailPage({super.key, required this.schoolId, required this.trip});

  final String schoolId;

  /// The trip as the list tab knew it — the first frame's content, so the
  /// page never opens blank while the live stream below is still loading.
  final SchoolTrip trip;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          trip.routeName.isEmpty
              ? S(
                  'Route ${trip.routeId}',
                  'الخط ${trip.routeId}',
                  fr: 'Itinéraire ${trip.routeId}',
                  es: 'Ruta ${trip.routeId}',
                ).of(context)
              : trip.routeName,
        ),
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: TripsRepository().watchTrip(
          schoolId: schoolId,
          tripId: trip.id,
        ),
        builder: (context, snapshot) {
          final data = snapshot.data?.data();
          final current = data == null
              ? trip
              : SchoolTrip.fromMap(trip.id, data);
          final boarded =
              (data?['boardedStudents'] as List?)
                  ?.whereType<String>()
                  .toSet() ??
              const <String>{};
          final droppedOff =
              (data?['droppedOffStudents'] as List?)
                  ?.whereType<String>()
                  .toSet() ??
              const <String>{};
          final stopOrder =
              (data?['stopOrder'] as List?)?.whereType<String>().toList() ??
              const <String>[];
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              _HeaderCard(trip: current),
              const SizedBox(height: AppSpacing.lg),
              _StudentsSection(
                schoolId: schoolId,
                trip: current,
                boarded: boarded,
                droppedOff: droppedOff,
                stopOrder: stopOrder,
              ),
              const SizedBox(height: AppSpacing.lg),
              AppButton.secondary(
                label: const S(
                  'Change history',
                  'سجل التغييرات',
                  fr: 'Historique des modifications',
                  es: 'Historial de cambios',
                ).of(context),
                icon: Icons.history,
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  builder: (_) => TripReassignmentHistorySheet(
                    schoolId: schoolId,
                    trip: current,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Not centralized in `domain_labels.dart` — `_tripStatusLabel` is kept as
/// a small per-file copy in every screen that needs it (see that file's doc
/// comment), so this page gets its own rather than reaching for a shared
/// helper that doesn't exist.
StatusTone _tripStatusTone(TripStatus status) => switch (status) {
  TripStatus.scheduled => StatusTone.neutral,
  TripStatus.starting => StatusTone.info,
  TripStatus.active => StatusTone.info,
  TripStatus.paused => StatusTone.warning,
  TripStatus.completed => StatusTone.success,
  TripStatus.cancelled => StatusTone.neutral,
  TripStatus.emergency => StatusTone.emergency,
};

String _tripStatusLabel(TripStatus status, BuildContext context) =>
    switch (status) {
      TripStatus.scheduled => const S(
        'Scheduled',
        'مجدولة',
        fr: 'Planifié',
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
        es: 'En pausa',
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

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({required this.trip});

  final SchoolTrip trip;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StatusBadge(
                label: _tripStatusLabel(trip.status, context),
                tone: _tripStatusTone(trip.status),
              ),
              // Note 26: a scheduled trip whose start time has passed
              // (beyond the 10-minute grace) is late — the admin and the
              // driver see the same flag, from the same shared rule.
              if (isTripLikelyDelayed(
                status: trip.status,
                scheduledAt: trip.scheduledAt,
              )) ...[
                const SizedBox(width: AppSpacing.sm),
                StatusBadge(
                  label: const S(
                    'Late',
                    'متأخرة',
                    fr: 'En retard',
                    es: 'Atrasado',
                  ).of(context),
                  tone: StatusTone.warning,
                ),
              ],
              const Spacer(),
              Text(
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
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          _FactRow(
            icon: Icons.directions_bus_outlined,
            label: const S(
              'Bus',
              'الأتوبيس',
              fr: 'Bus',
              es: 'Autobús',
            ).of(context),
            value: '${trip.busName} (${trip.busPlateNumber})',
          ),
          const SizedBox(height: AppSpacing.sm),
          _FactRow(
            icon: Icons.person_outline,
            label: const S(
              'Driver',
              'السائق',
              fr: 'Chauffeur',
              es: 'Conductor',
            ).of(context),
            value: trip.driverName,
          ),
          const SizedBox(height: AppSpacing.sm),
          _FactRow(
            icon: Icons.schedule_outlined,
            label: const S(
              'Scheduled',
              'الموعد',
              fr: 'Prévu',
              es: 'Programado',
            ).of(context),
            value: DateFormat.yMMMd().add_jm().format(trip.scheduledAt),
          ),
          if (trip.startedAt != null) ...[
            const SizedBox(height: AppSpacing.sm),
            _FactRow(
              icon: Icons.play_arrow_outlined,
              label: const S(
                'Started',
                'بدأت',
                fr: 'Début',
                es: 'Inicio',
              ).of(context),
              value: DateFormat.yMMMd().add_jm().format(trip.startedAt!),
            ),
          ],
          if (trip.completedAt != null) ...[
            const SizedBox(height: AppSpacing.sm),
            _FactRow(
              icon: Icons.check_circle_outline,
              label: const S(
                'Finished',
                'انتهت',
                fr: 'Terminé',
                es: 'Terminado',
              ).of(context),
              value: DateFormat.yMMMd().add_jm().format(trip.completedAt!),
            ),
          ],
          if (trip.cancelledAt != null) ...[
            const SizedBox(height: AppSpacing.sm),
            _FactRow(
              icon: Icons.cancel_outlined,
              label: const S(
                'Cancelled',
                'ملغاة',
                fr: 'Annulé',
                es: 'Cancelado',
              ).of(context),
              value: DateFormat.yMMMd().add_jm().format(trip.cancelledAt!),
            ),
          ],
        ],
      ),
    );
  }
}

class _FactRow extends StatelessWidget {
  const _FactRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 16, color: colors.textMuted),
        const SizedBox(width: AppSpacing.sm),
        SizedBox(
          width: 90,
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.textMuted,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

/// Every student on the route, in the trip's own stop order when one
/// exists, each with where they are in the trip: waiting, on board, or
/// dropped off. Students with no stop-order position yet (the trip hasn't
/// started) follow in name order.
class _StudentsSection extends StatelessWidget {
  const _StudentsSection({
    required this.schoolId,
    required this.trip,
    required this.boarded,
    required this.droppedOff,
    required this.stopOrder,
  });

  final String schoolId;
  final SchoolTrip trip;
  final Set<String> boarded;
  final Set<String> droppedOff;
  final List<String> stopOrder;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          const S(
            'Students',
            'الطلاب',
            fr: 'Élèves',
            es: 'Alumnos',
          ).of(context),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: StudentsRepository().watchStudentsForRoute(
            schoolId: schoolId,
            routeId: trip.routeId,
          ),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            // The computed order when the trip has one; name order for
            // anyone outside it (a trip that hasn't started yet).
            final students = orderStudentsForTrip(
              (snapshot.data?.docs ?? [])
                  .map((doc) => Student.fromMap(doc.id, doc.data()))
                  .toList(),
              stopOrder,
            );
            if (students.isEmpty) {
              return Text(
                const S(
                  'No students on this route yet.',
                  'لسه مفيش طلاب على الخط ده.',
                  fr: 'Aucun élève sur cet itinéraire pour le moment.',
                  es: 'Aún no hay alumnos en esta ruta.',
                ).of(context),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.textMuted,
                ),
              );
            }
            return Container(
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(AppRadius.lg),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < students.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _StudentRow(
                      student: students[i],
                      isBoarded: boarded.contains(students[i].id),
                      isDroppedOff: droppedOff.contains(students[i].id),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _StudentRow extends StatelessWidget {
  const _StudentRow({
    required this.student,
    required this.isBoarded,
    required this.isDroppedOff,
  });

  final Student student;
  final bool isBoarded;
  final bool isDroppedOff;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final (label, tone) = isDroppedOff
        ? (
            const S(
              'Dropped off',
              'نزل',
              fr: 'Déposé',
              es: 'Bajado',
            ).of(context),
            StatusTone.info,
          )
        : isBoarded
        ? (
            const S(
              'On board',
              'على الأتوبيس',
              fr: 'À bord',
              es: 'A bordo',
            ).of(context),
            StatusTone.success,
          )
        : (
            const S(
              'Waiting',
              'في الانتظار',
              fr: 'En attente',
              es: 'Esperando',
            ).of(context),
            StatusTone.neutral,
          );
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          Icon(Icons.person_outline, size: 18, color: colors.textMuted),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              student.name,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          StatusBadge(label: label, tone: tone),
        ],
      ),
    );
  }
}
