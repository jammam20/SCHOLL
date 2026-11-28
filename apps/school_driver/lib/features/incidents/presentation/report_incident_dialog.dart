import 'package:flutter/material.dart';
import 'package:school_shared/school_shared.dart';

import '../../../design/driver_design.dart';

import '../data/incidents_repository.dart';

String incidentTypeLabel(IncidentType type, BuildContext context) {
  return switch (type) {
    IncidentType.accident => const S(
      'Accident',
      'حادث',
      fr: 'Accident',
      es: 'Accidente',
    ).of(context),
    IncidentType.vehicleBreakdown => const S(
      'Vehicle breakdown',
      'عطل في المركبة',
      fr: 'Panne du véhicule',
      es: 'Avería del vehículo',
    ).of(context),
    IncidentType.studentMedical => const S(
      'Student medical',
      'حالة طبية لطالب',
      fr: "Urgence médicale d'un élève",
      es: 'Emergencia médica de un alumno',
    ).of(context),
    IncidentType.studentBehavior => const S(
      'Student behavior',
      'سلوك طالب',
      fr: "Comportement d'un élève",
      es: 'Comportamiento de un alumno',
    ).of(context),
    IncidentType.routeBlocked => const S(
      'Route blocked',
      'الطريق مغلق',
      fr: 'Route bloquée',
      es: 'Ruta bloqueada',
    ).of(context),
    IncidentType.policeEmergency => const S(
      'Police / authorities',
      'الشرطة / الجهات المختصة',
      fr: 'Police / autorités',
      es: 'Policía / autoridades',
    ).of(context),
    IncidentType.other => const S(
      'Other',
      'أخرى',
      fr: 'Autre',
      es: 'Otro',
    ).of(context),
  };
}

String incidentSeverityLabel(IncidentSeverity severity, BuildContext context) {
  return switch (severity) {
    IncidentSeverity.low => const S(
      'Low',
      'منخفضة',
      fr: 'Faible',
      es: 'Baja',
    ).of(context),
    IncidentSeverity.medium => const S(
      'Medium',
      'متوسطة',
      fr: 'Moyenne',
      es: 'Media',
    ).of(context),
    IncidentSeverity.high => const S(
      'High',
      'عالية',
      fr: 'Élevée',
      es: 'Alta',
    ).of(context),
  };
}

/// Collects an incident report and files it. Unlike the emergency flow this
/// doesn't go through TripsBloc at all — filing an incident changes nothing
/// about the trip's own status (see IncidentsRepository's class doc), so
/// there's no trip state for the bloc to own here, and routing it through
/// the trip lifecycle bloc would only invite exactly the escalation this
/// feature is defined to avoid.
Future<void> showReportIncidentDialog(
  BuildContext context, {
  required String schoolId,
  required String tripId,
  required String busId,
  required String routeId,
}) async {
  final result =
      await showDialog<
        ({IncidentType type, IncidentSeverity severity, String? notes})
      >(context: context, builder: (_) => const _IncidentDialog());
  if (result == null || !context.mounted) return;

  try {
    await IncidentsRepository().reportIncident(
      schoolId: schoolId,
      tripId: tripId,
      busId: busId,
      routeId: routeId,
      type: result.type,
      severity: result.severity,
      notes: result.notes,
    );
  } catch (error) {
    if (!context.mounted) return;
    AppSnackbar.error(context, error.toString());
    return;
  }

  if (!context.mounted) return;
  AppSnackbar.success(
    context,
    const S(
      'Incident reported to your school.',
      'تم إبلاغ مدرستك بالحادثة.',
      fr: 'Incident signalé à votre école.',
      es: 'Incidente reportado a tu escuela.',
    ).of(context),
  );
}

class _IncidentDialog extends StatefulWidget {
  const _IncidentDialog();

  @override
  State<_IncidentDialog> createState() => _IncidentDialogState();
}

class _IncidentDialogState extends State<_IncidentDialog> {
  IncidentType _type = IncidentType.routeBlocked;
  // Medium is the honest default: most operational reports are routine,
  // and a driver who means "urgent" should have to say so — the reverse
  // (default high) would train the school to ignore the field.
  IncidentSeverity _severity = IncidentSeverity.medium;
  final _notes = TextEditingController();

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;

    return AlertDialog(
      // Insets rather than the dialog default, so the type list has room to
      // be a list of real targets instead of a dropdown.
      insetPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.xl,
      ),
      title: Row(
        children: [
          Icon(Icons.assignment_late_outlined, color: colors.info),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              const S(
                'Report incident',
                'الإبلاغ عن حادثة',
                fr: 'Signaler un incident',
                es: 'Reportar incidente',
              ).of(context),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                const S(
                  'For operational issues that are not an emergency. Your trip '
                      'keeps running and parents are not alerted.',
                  'للمشكلات التشغيلية غير الطارئة. رحلتك تكمل عادي ومش هيتم '
                      'تنبيه أولياء الأمور.',
                  fr:
                      'Pour les problèmes opérationnels qui ne sont pas une '
                      'urgence. Votre trajet continue et les parents ne sont '
                      'pas alertés.',
                  es:
                      'Para problemas operativos que no son una emergencia. '
                      'Tu viaje continúa y no se avisa a los padres.',
                ).of(context),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              // Every type visible at once, each its own target. The
              // dropdown this replaces hid six of the seven behind a tap
              // and put the whole list inside a menu the driver had to
              // read while the bus was stopped in traffic. The value
              // written to Firestore is unchanged.
              for (final type in IncidentType.values) ...[
                DriverChoiceRow(
                  label: incidentTypeLabel(type, context),
                  selected: _type == type,
                  onTap: () => setState(() => _type = type),
                ),
                const SizedBox(height: AppSpacing.xs),
              ],
              const SizedBox(height: AppSpacing.md),
              // Note 29: how bad is it — the school triages a high-severity
              // breakdown before a low-severity one, and without this field
              // every report arrived looking the same.
              Text(
                const S(
                  'Severity',
                  'الخطورة',
                  fr: 'Gravité',
                  es: 'Gravedad',
                ).of(context),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              for (final severity in IncidentSeverity.values) ...[
                DriverChoiceRow(
                  label: incidentSeverityLabel(severity, context),
                  selected: _severity == severity,
                  tone: switch (severity) {
                    IncidentSeverity.low => colors.info,
                    IncidentSeverity.medium => colors.warning,
                    IncidentSeverity.high => colors.emergency,
                  },
                  onTap: () => setState(() => _severity = severity),
                ),
                const SizedBox(height: AppSpacing.xs),
              ],
              const SizedBox(height: AppSpacing.sm),
              TextField(
                controller: _notes,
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
          onPressed: () => Navigator.pop(context, (
            type: _type,
            severity: _severity,
            notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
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
