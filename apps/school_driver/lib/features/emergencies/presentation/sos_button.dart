import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:school_shared/school_shared.dart';

import '../../../design/driver_design.dart';
import '../../trips/presentation/bloc/trips_bloc.dart';

/// A true one-tap SOS: no type, no notes, no form — a driver in a real
/// emergency should not be filling in a dropdown. The accidental-activation
/// guard is a press-and-hold rather than a confirmation dialog, because a
/// dialog is another thing to read and dismiss at the worst possible
/// moment; a plain tap explains the gesture instead of doing nothing
/// silently, and the button visibly swells while held so the gesture reads
/// as *charging* rather than as nothing happening.
///
/// Lives here, shared by the trip list and the trip workspace, rather than
/// being re-implemented on each: it raises the *same*
/// [TripEmergencyRequested] event the type+notes dialog does, so there is
/// one emergency-raising path in this app however the driver reaches it.
/// Both end at EmergenciesRepository.createEmergency.
class SosButton extends StatefulWidget {
  const SosButton({
    super.key,
    required this.schoolId,
    required this.tripId,
    this.compact = false,
  });

  final String schoolId;
  final String tripId;

  /// A square, icon-only form for when the button is docked beside another
  /// action rather than floating on its own. The gesture, the semantics and
  /// the event it raises are identical — only the label is dropped, and the
  /// glyph is the international SOS mark rather than a word that would have
  /// to be read.
  final bool compact;

  @override
  State<SosButton> createState() => _SosButtonState();
}

class _SosButtonState extends State<SosButton> {
  bool _holding = false;

  void _raise(BuildContext context) {
    HapticFeedback.heavyImpact();
    context.read<TripsBloc>().add(
      TripEmergencyRequested(
        schoolId: widget.schoolId,
        tripId: widget.tripId,
        emergencyType: EmergencyType.other,
      ),
    );
    AppSnackbar.error(
      context,
      const S(
        'SOS sent. Your school has been alerted.',
        'تم إرسال نداء الطوارئ. تم تنبيه مدرستك.',
        fr: 'SOS envoyé. Votre école a été alertée.',
        es: 'SOS enviado. Se ha alertado a tu escuela.',
      ).of(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final motion = DriverMotion.of(context);
    final foreground = driverForegroundOn(colors.emergency);

    return Semantics(
      button: true,
      label: const S(
        'SOS. Press and hold to raise an emergency.',
        'نداء طوارئ. اضغط مطولاً للإبلاغ عن حالة طوارئ.',
        fr: 'SOS. Appuyez de manière prolongée pour signaler une urgence.',
        es: 'SOS. Mantén presionado para reportar una emergencia.',
      ).of(context),
      // The button says "Hold for SOS"; the wrapper says the same plus the
      // gesture. Only one of them should reach a screen reader.
      excludeSemantics: true,
      child: AnimatedScale(
        scale: _holding ? 1.06 : 1,
        duration: motion(DriverDurations.statusChange),
        curve: motion.curve,
        child: Material(
          color: colors.emergency,
          shape: widget.compact
              ? RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                )
              : const StadiumBorder(),
          elevation: widget.compact ? 4 : 8,
          child: InkWell(
            customBorder: widget.compact
                ? RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                  )
                : const StadiumBorder(),
            onLongPress: () {
              setState(() => _holding = false);
              _raise(context);
            },
            onTapDown: (_) => setState(() => _holding = true),
            onTapCancel: () => setState(() => _holding = false),
            onTap: () {
              setState(() => _holding = false);
              AppSnackbar.info(
                context,
                const S(
                  'Press and hold SOS to raise an emergency.',
                  'اضغط مطولاً على زر الطوارئ للإبلاغ.',
                  fr:
                      'Appuyez de manière prolongée sur SOS pour signaler une '
                      'urgence.',
                  es: 'Mantén presionado SOS para reportar una emergencia.',
                ).of(context),
              );
            },
            child: widget.compact
                ? SizedBox(
                    width: DriverSizes.primaryAction,
                    height: DriverSizes.primaryAction,
                    child: Icon(Icons.sos_rounded, color: foreground, size: 30),
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xl,
                      vertical: AppSpacing.lg,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.sos_rounded, color: foreground, size: 26),
                        const SizedBox(width: AppSpacing.sm),
                        Text(
                          const S(
                            'Hold for SOS',
                            'اضغط مطولاً للطوارئ',
                            fr: 'Maintenir pour SOS',
                            es: 'Mantener para SOS',
                          ).of(context),
                          style: TextStyle(
                            color: foreground,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.3,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
