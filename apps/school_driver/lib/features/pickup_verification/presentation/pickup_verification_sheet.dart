import 'package:flutter/material.dart';
import 'package:school_shared/school_shared.dart';

import '../../../design/driver_design.dart';

import '../data/pickup_verification_repository.dart';

String pickupMethodLabel(
  PickupVerificationMethod method,
  BuildContext context,
) {
  return switch (method) {
    PickupVerificationMethod.driverManual => const S(
      'Visual check',
      'تأكيد بالنظر',
      fr: 'Vérification visuelle',
      es: 'Verificación visual',
    ).of(context),
    PickupVerificationMethod.qrCode => const S(
      'QR code',
      'رمز QR',
      fr: 'Code QR',
      es: 'Código QR',
    ).of(context),
    PickupVerificationMethod.otp => const S(
      'One-time code',
      'رمز لمرة واحدة',
      fr: 'Code à usage unique',
      es: 'Código de un solo uso',
    ).of(context),
  };
}

/// Records who collected (or is collecting) a student. Opened from a
/// student's row in the trip's stop list, so it works both for an
/// about-to-be-picked-up student and for a hand-over at drop-off.
Future<void> showPickupVerificationSheet(
  BuildContext context, {
  required String schoolId,
  required String tripId,
  required Student student,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    // The inset is read from the *sheet's* own context, not the caller's:
    // this sheet has several text fields, and reading the opening context
    // would capture the inset once (zero, before any keyboard) and never
    // lift the content off the keyboard when one appears.
    // `useSafeArea` is not enough here: it would also inset the *top*, and a
    // modal sheet is already anchored below the status bar. What this sheet
    // actually needs is the bottom inset — `showModalBottomSheet` lays its
    // content out over the gesture-navigation bar, so the last field and the
    // confirm button otherwise sit underneath it.
    useSafeArea: false,
    builder: (sheetContext) => Padding(
      padding: EdgeInsets.only(
        // `padding` rather than `viewPadding`: when the keyboard is open it
        // collapses to zero, so the two insets don't stack into dead space
        // above the keyboard.
        bottom:
            MediaQuery.viewInsetsOf(sheetContext).bottom +
            MediaQuery.paddingOf(sheetContext).bottom,
      ),
      child: _PickupVerificationSheet(
        schoolId: schoolId,
        tripId: tripId,
        student: student,
      ),
    ),
  );
}

class _PickupVerificationSheet extends StatefulWidget {
  const _PickupVerificationSheet({
    required this.schoolId,
    required this.tripId,
    required this.student,
  });

  final String schoolId;
  final String tripId;
  final Student student;

  @override
  State<_PickupVerificationSheet> createState() =>
      _PickupVerificationSheetState();
}

class _PickupVerificationSheetState extends State<_PickupVerificationSheet> {
  final _repository = PickupVerificationRepository();
  final _code = TextEditingController();
  final _otherName = TextEditingController();
  final _notes = TextEditingController();

  PickupVerificationMethod _method = PickupVerificationMethod.driverManual;
  // Null means "the parent themselves / nobody from the authorized list" —
  // the sheet then falls back to the free-text name field.
  AuthorizedPickupPerson? _person;
  bool _submitting = false;

  @override
  void dispose() {
    _code.dispose();
    _otherName.dispose();
    _notes.dispose();
    super.dispose();
  }

  bool get _isCodeMethod => _method != PickupVerificationMethod.driverManual;

  String? get _personName {
    if (_person != null) return _person!.name;
    final typed = _otherName.text.trim();
    return typed.isEmpty ? null : typed;
  }

  Future<void> _submit({required bool driverConfirmed}) async {
    setState(() => _submitting = true);

    final PickupVerificationStatus status;
    try {
      status = await _repository.recordVerification(
        schoolId: widget.schoolId,
        tripId: widget.tripId,
        studentId: widget.student.id,
        method: _method,
        driverConfirmed: driverConfirmed,
        authorizedPersonName: _personName,
        presentedCode: _code.text,
        notes: _notes.text,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      AppSnackbar.error(context, error.toString());
      return;
    }

    if (!mounted) return;
    Navigator.of(context).pop();

    switch (status) {
      case PickupVerificationStatus.verified:
        AppSnackbar.success(
          context,
          const S(
            'Pickup verified.',
            'تم التحقق من الاستلام.',
            fr: 'Prise en charge vérifiée.',
            es: 'Recogida verificada.',
          ).of(context),
        );
      case PickupVerificationStatus.failed:
        AppSnackbar.error(
          context,
          const S(
            'Recorded as not verified. Tell your school administrator.',
            'تم التسجيل كغير مُتحقق منه. أبلغ أدمن مدرستك.',
            fr:
                "Enregistré comme non vérifié. Prévenez l'administrateur "
                'de votre école.',
            es:
                'Registrado como no verificado. Avisa al administrador '
                'de tu escuela.',
          ).of(context),
        );
      case PickupVerificationStatus.pending:
        AppSnackbar.info(
          context,
          const S(
            'Attempt recorded as pending — the code was saved for the school '
                'to check.',
            'تم تسجيل المحاولة كقيد المراجعة — تم حفظ الرمز لتراجعه المدرسة.',
            fr:
                'Tentative enregistrée comme en attente — le code a été '
                "sauvegardé pour vérification par l'école.",
            es:
                'Intento registrado como pendiente — el código se '
                'guardó para que la escuela lo revise.',
          ).of(context),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final people = widget.student.authorizedPickupPersons;

    // top: false — this is a bottom sheet, anchored to the screen's
    // bottom edge, so only that inset (the gesture-nav area a keyboard's
    // own viewInsets padding above does not cover) is this widget's
    // concern.
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          0,
          AppSpacing.lg,
          AppSpacing.xl2,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Whose handover this is, said once and large. The sheet used to
            // open with a title and the child's name in caption grey, which
            // is the wrong emphasis for the one fact the driver must get
            // right before confirming anything.
            Row(
              children: [
                DriverIconTile(
                  icon: Icons.verified_user_outlined,
                  color: colors.info,
                  size: 44,
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.student.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        const S(
                          'Verify pickup',
                          'التحقق من الاستلام',
                          fr: 'Vérifier la prise en charge',
                          es: 'Verificar recogida',
                        ).of(context),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            DriverSection(
              title: const S(
                'How are you verifying?',
                'بتتحقق إزاي؟',
                fr: 'Comment vérifiez-vous ?',
                es: '¿Cómo estás verificando?',
              ).of(context),
            ),
            const SizedBox(height: AppSpacing.sm),
            // A `SegmentedButton` put three methods in one short strip of
            // text-height targets; each is now its own row at the app's tap
            // floor. The selected value, and everything it drives below, is
            // unchanged.
            for (final method in PickupVerificationMethod.values) ...[
              DriverChoiceRow(
                label: pickupMethodLabel(method, context),
                selected: _method == method,
                onTap: _submitting
                    ? () {}
                    : () => setState(() => _method = method),
              ),
              const SizedBox(height: AppSpacing.xs),
            ],
            if (people.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              DriverSection(
                title: const S(
                  'Who is collecting?',
                  'مين اللي بيستلم؟',
                  fr: 'Qui vient chercher ?',
                  es: '¿Quién recoge?',
                ).of(context),
              ),
              const SizedBox(height: AppSpacing.sm),
              for (final person in people) ...[
                DriverChoiceRow(
                  label: person.relationship == null
                      ? person.name
                      : '${person.name} · ${person.relationship}',
                  selected: _person?.id == person.id,
                  onTap: _submitting
                      ? () {}
                      : () => setState(() => _person = person),
                ),
                const SizedBox(height: AppSpacing.xs),
              ],
              DriverChoiceRow(
                label: const S(
                  'Someone else',
                  'شخص آخر',
                  fr: "Quelqu'un d'autre",
                  es: 'Otra persona',
                ).of(context),
                selected: _person == null,
                tone: colors.warning,
                onTap: _submitting
                    ? () {}
                    : () => setState(() => _person = null),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            if (_person == null) ...[
              TextField(
                controller: _otherName,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: people.isEmpty
                      ? const S(
                          'Who is collecting? (optional)',
                          'مين اللي بيستلم؟ (اختياري)',
                          fr: 'Qui vient chercher ? (facultatif)',
                          es: '¿Quién recoge? (opcional)',
                        ).of(context)
                      : const S(
                          "Their name (optional)",
                          'اسمه (اختياري)',
                          fr: 'Son nom (facultatif)',
                          es: 'Su nombre (opcional)',
                        ).of(context),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            if (_isCodeMethod) ...[
              TextField(
                controller: _code,
                enabled: !_submitting,
                decoration: InputDecoration(
                  labelText: const S(
                    'Code they presented',
                    'الرمز اللي قدّمه',
                    fr: 'Code présenté',
                    es: 'Código presentado',
                  ).of(context),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              DriverAlertBanner(
                level: DriverAlertLevel.warning,
                title: const S(
                  'Saved as pending, not verified',
                  'هيتسجل كقيد المراجعة، مش كمُتحقق منه',
                  fr: 'Enregistré en attente, pas vérifié',
                  es: 'Guardado como pendiente, no verificado',
                ).of(context),
                message: const S(
                  'This app has no parent-generated code to check against yet, '
                      'so the school confirms it.',
                  'التطبيق لسه مفيهوش رمز من ولي الأمر يتم المطابقة عليه، '
                      'فالمدرسة هي اللي هتأكده.',
                  fr:
                      "Cette application n'a pas encore de code généré par le "
                      "parent à vérifier, c'est donc l'école qui le confirme.",
                  es:
                      'Esta aplicación aún no tiene un código generado por el '
                      'padre para verificar, así que lo confirma la escuela.',
                ).of(context),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            TextField(
              controller: _notes,
              maxLines: 2,
              enabled: !_submitting,
              decoration: InputDecoration(
                labelText: const S(
                  'Notes (optional)',
                  'ملاحظات (اختياري)',
                  fr: 'Notes (facultatif)',
                  es: 'Notas (opcional)',
                ).of(context),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            if (_isCodeMethod)
              DriverPrimaryAction(
                label: const S(
                  'Record attempt',
                  'تسجيل المحاولة',
                  fr: 'Enregistrer la tentative',
                  es: 'Registrar intento',
                ).of(context),
                icon: Icons.pending_actions_outlined,
                loading: _submitting,
                onPressed: () => _submit(driverConfirmed: false),
              )
            else ...[
              DriverPrimaryAction(
                label: const S(
                  'Confirm handover',
                  'تأكيد التسليم',
                  fr: 'Confirmer la remise',
                  es: 'Confirmar entrega',
                ).of(context),
                icon: Icons.verified_user_outlined,
                loading: _submitting,
                onPressed: () => _submit(driverConfirmed: true),
              ),
              const SizedBox(height: AppSpacing.sm),
              SizedBox(
                width: double.infinity,
                child: DriverSecondaryAction(
                  label: const S(
                    "Couldn't verify",
                    'تعذّر التحقق',
                    fr: 'Impossible de vérifier',
                    es: 'No se pudo verificar',
                  ).of(context),
                  icon: Icons.person_off_outlined,
                  tone: colors.error,
                  onPressed: _submitting
                      ? null
                      : () => _submit(driverConfirmed: false),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
