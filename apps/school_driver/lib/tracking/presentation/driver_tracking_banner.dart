import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:school_shared/school_shared.dart';

import '../../features/trips/domain/trip_operation_exception.dart';
import '../domain/driver_tracking_status.dart';

/// The driver-facing text for a failed trip action, in the app's language.
///
/// Every `TripOperationError` is covered. It used to translate only
/// `busCapacityExceeded` and return null for the rest, which meant each
/// call site silently fell through to the raw English
/// `TripOperationException.message` thrown by the repositories — so a
/// driver running the app in Arabic still got "This trip could not be
/// found." Returning a non-null string for every code is what closes that.
///
/// Kept as the single mapping point rather than translating the throw
/// sites: the repositories throw from inside Firestore transactions and
/// have no BuildContext, so the code travels up as a typed enum and only
/// becomes words here.
String tripOperationErrorMessage(
  TripOperationError code,
  BuildContext context,
) => switch (code) {
  TripOperationError.busCapacityExceeded => const S(
    'Bus capacity reached.',
    'تم الوصول للسعة القصوى للأتوبيس.',
    fr: "Capacité du bus atteinte.",
    es: 'Se alcanzó la capacidad del autobús.',
  ).of(context),
  TripOperationError.unauthorized => const S(
    'You are not the driver assigned to this trip.',
    'إنت مش السواق المكلف بالرحلة دي.',
    fr: "Vous n'êtes pas le chauffeur affecté à ce trajet.",
    es: 'No eres el conductor asignado a este viaje.',
  ).of(context),
  TripOperationError.tripNotFound => const S(
    'This trip could not be found.',
    'الرحلة دي مش موجودة.',
    fr: 'Ce trajet est introuvable.',
    es: 'No se encontró este viaje.',
  ).of(context),
  TripOperationError.studentNotOnTrip => const S(
    "This student isn't on this trip's stop order.",
    'الطالب ده مش ضمن محطات الرحلة دي.',
    fr: "Cet élève ne figure pas dans les arrêts de ce trajet.",
    es: 'Este alumno no está en las paradas de este viaje.',
  ).of(context),
  TripOperationError.studentAbsent => const S(
    'This student is marked absent today and cannot be boarded.',
    'الطالب ده مسجل غايب النهاردة ومينفعش يركب.',
    fr: "Cet élève est noté absent aujourd'hui et ne peut pas monter.",
    es: 'Este alumno está marcado como ausente hoy y no puede subir.',
  ).of(context),
  TripOperationError.studentNotBoarded => const S(
    "This student hasn't been picked up on this trip yet.",
    'الطالب ده لسه ما اتحملش في الرحلة دي.',
    fr: "Cet élève n'a pas encore été pris en charge sur ce trajet.",
    es: 'Este alumno aún no ha sido recogido en este viaje.',
  ).of(context),
  TripOperationError.tripNotActive => const S(
    'This can only be done while the trip is active.',
    'ده ينفع بس والرحلة شغالة.',
    fr: 'Possible uniquement pendant que le trajet est en cours.',
    es: 'Esto solo se puede hacer mientras el viaje está en curso.',
  ).of(context),
  TripOperationError.invalidTransition => const S(
    "This trip can't move to that status from where it is now.",
    'الرحلة مينفعش تتنقل للحالة دي من وضعها الحالي.',
    fr: "Ce trajet ne peut pas passer à ce statut depuis son état actuel.",
    es: 'Este viaje no puede pasar a ese estado desde su estado actual.',
  ).of(context),
  TripOperationError.invalidStopOrder => const S(
    "That order doesn't match who's actually on this trip.",
    'الترتيب ده مش مطابق للطلاب اللي فعلاً في الرحلة.',
    fr: "Cet ordre ne correspond pas aux élèves réellement sur ce trajet.",
    es: 'Ese orden no coincide con quiénes van realmente en este viaje.',
  ).of(context),
  TripOperationError.emergencyAlreadyActive => const S(
    'An active emergency already exists for this trip.',
    'في حالة طوارئ نشطة بالفعل للرحلة دي.',
    fr: "Une urgence est déjà en cours pour ce trajet.",
    es: 'Ya existe una emergencia activa para este viaje.',
  ).of(context),
  TripOperationError.locationUnavailable => const S(
    'Your current location is unavailable.',
    'موقعك الحالي مش متاح.',
    fr: 'Votre position actuelle est indisponible.',
    es: 'Tu ubicación actual no está disponible.',
  ).of(context),
  TripOperationError.notNearPickupPoint => const S(
    "You need to be at the student's own pickup point to record this. "
        'Move closer and try again.',
    'محتاج تكون عند نقطة استلام الطالب نفسها عشان تسجّل ده. اقرب أكتر '
        'وجرب تاني.',
    fr:
        "Vous devez être au point de ramassage de l'élève pour "
        'enregistrer ceci. Rapprochez-vous et réessayez.',
    es:
        'Debes estar en el punto de recogida del alumno para registrar '
        'esto. Acércate e inténtalo de nuevo.',
  ).of(context),
  TripOperationError.notNearSchool => const S(
    'You need to be close to the school to drop off students. Move '
        'closer and try again.',
    'محتاج تكون قريب من المدرسة عشان تنزّل الطلاب. اقرب أكتر وجرب تاني.',
    fr:
        "Vous devez être proche de l'école pour déposer les élèves. "
        'Rapprochez-vous et réessayez.',
    es:
        'Debes estar cerca de la escuela para bajar a los alumnos. '
        'Acércate e inténtalo de nuevo.',
  ).of(context),
};

/// How to present one [DriverTrackingStatus] transition to the driver —
/// Production hardening: GPS failure handling, requirement D ("the driver
/// UI must clearly communicate important failures") and E/F (never claim
/// success unless it actually happened). Returns `null` for the states that
/// should stay silent: `starting`/`stopped` are routine, and `tracking`
/// itself is deliberately never announced (requirement E — there is no
/// "tracking started successfully" toast, only ever a failure or a
/// recovery-from-failure).
({String message, DriverTrackingTone tone})? driverTrackingStatusPresentation(
  DriverTrackingStatus status,
  BuildContext context,
) => switch (status) {
  DriverTrackingStatus.permissionDenied => (
    message: const S(
      'Location permission is required to share your live location.',
      'محتاجين إذن الموقع عشان نقدر نشارك موقعك الحي.',
      fr: "L'autorisation de localisation est nécessaire pour partager votre position en direct.",
      es: 'Se necesita permiso de ubicación para compartir tu ubicación en directo.',
    ).of(context),
    tone: DriverTrackingTone.error,
  ),
  DriverTrackingStatus.permissionPermanentlyDenied => (
    message: const S(
      'Location permission is required. Enable it from your device settings.',
      'محتاجين إذن الموقع. فعّله من إعدادات الجهاز.',
      fr: "L'autorisation de localisation est nécessaire. Activez-la dans les réglages de votre appareil.",
      es: 'Se necesita permiso de ubicación. Actívalo en los ajustes de tu dispositivo.',
    ).of(context),
    tone: DriverTrackingTone.error,
  ),
  DriverTrackingStatus.locationServiceDisabled => (
    message: const S(
      'Location services are disabled on this device.',
      'خدمة الموقع متوقفة على الجهاز ده.',
      fr: 'La localisation est désactivée sur cet appareil.',
      es: 'La ubicación está desactivada en este dispositivo.',
    ).of(context),
    tone: DriverTrackingTone.error,
  ),
  DriverTrackingStatus.gpsError => (
    message: const S(
      'GPS signal lost.',
      'إشارة تحديد الموقع اتقطعت.',
      fr: 'Signal GPS perdu.',
      es: 'Señal GPS perdida.',
    ).of(context),
    tone: DriverTrackingTone.error,
  ),
  DriverTrackingStatus.staleLocation => (
    message: const S(
      "Your location hasn't updated in a while — check your GPS signal.",
      'موقعك مش بيتحدث من شوية — راجع إشارة تحديد الموقع.',
      fr: "Votre position n'a pas été actualisée depuis un moment — vérifiez votre signal GPS.",
      es: 'Tu ubicación no se actualiza desde hace un rato — revisa la señal GPS.',
    ).of(context),
    tone: DriverTrackingTone.warning,
  ),
  DriverTrackingStatus.networkError => (
    message: const S(
      'Connection lost — reconnecting…',
      'الاتصال انقطع — جاري إعادة الاتصال…',
      fr: 'Connexion perdue — reconnexion…',
      es: 'Conexión perdida — reconectando…',
    ).of(context),
    tone: DriverTrackingTone.warning,
  ),
  DriverTrackingStatus.reconnecting => (
    message: const S(
      'Connection lost — reconnecting…',
      'الاتصال انقطع — جاري إعادة الاتصال…',
      fr: 'Connexion perdue — reconnexion…',
      es: 'Conexión perdida — reconectando…',
    ).of(context),
    tone: DriverTrackingTone.warning,
  ),
  DriverTrackingStatus.firebaseWriteError => (
    message: const S(
      "Couldn't update your location — retrying…",
      'تعذر تحديث موقعك — جاري المحاولة تاني…',
      fr: "Impossible d'actualiser votre position — nouvelle tentative…",
      es: 'No se pudo actualizar tu ubicación — reintentando…',
    ).of(context),
    tone: DriverTrackingTone.warning,
  ),
  DriverTrackingStatus.recovered => (
    message: const S(
      'Location updates recovered.',
      'رجعت تحديثات الموقع تاني.',
      fr: 'Les mises à jour de position ont repris.',
      es: 'Se restablecieron las actualizaciones de ubicación.',
    ).of(context),
    tone: DriverTrackingTone.success,
  ),
  DriverTrackingStatus.tracking ||
  DriverTrackingStatus.starting ||
  DriverTrackingStatus.stopped => null,
};

/// Maps directly onto `AppSnackbar`'s per-outcome static methods
/// (success/error/warning) — kept as its own tiny enum rather than a direct
/// `void Function(BuildContext, String)` so a widget test can assert on
/// *which* tone was chosen without needing to mock `ScaffoldMessenger`.
enum DriverTrackingTone { success, error, warning }

/// Whether this status's snackbar should offer a direct path to actually
/// fix it, rather than just naming the problem.
///
/// [DriverTrackingStatus.permissionPermanentlyDenied] means Android will
/// not show its own permission dialog again — `Geolocator.requestPermission`
/// just returns the same denial instantly — so system settings is the only
/// way out. [DriverTrackingStatus.locationServiceDisabled] means the
/// device's location service itself (not this app's permission) is off, so
/// the *location* settings screen, not the app's own, is what's needed. Both
/// call sites that show this status's snackbar (the trip list and the trip
/// detail page) use this one function so they can never disagree about
/// which failures are actionable.
///
/// On the web neither applies: there is no settings screen to open —
/// `Geolocator.openAppSettings()` and `openLocationSettings()` both throw
/// UnsupportedError there — so no UI must ever offer them on the web. A
/// permanently-denied permission on the web is fixed from the browser's
/// own lock icon instead (see [trackingStatusNeedsBrowserInstructions]).
/// [isWeb] defaults to the real `kIsWeb` and exists only so the web branch
/// is unit-testable on the VM.
bool driverTrackingNeedsSettingsAction(
  DriverTrackingStatus status, {
  bool isWeb = kIsWeb,
}) =>
    !isWeb &&
    (status == DriverTrackingStatus.permissionPermanentlyDenied ||
        status == DriverTrackingStatus.locationServiceDisabled);

/// Whether [status] needs the browser's own re-enable instructions
/// instead of a settings button: on the web a permanently-denied
/// permission can only be re-granted from the browser's lock icon, and
/// the browser will never show its permission prompt again for this site.
/// Offering "Open settings" there would throw UnsupportedError; showing
/// these steps is the only working next step.
/// [isWeb] defaults to the real `kIsWeb` and exists only so the web branch
/// is unit-testable on the VM.
bool trackingStatusNeedsBrowserInstructions(
  DriverTrackingStatus status, {
  bool isWeb = kIsWeb,
}) => isWeb && status == DriverTrackingStatus.permissionPermanentlyDenied;

/// Whether the driver UI should still show the location-permission
/// problem for [status]. A live position that has actually arrived proves
/// the recorded failure stale — the trip is being tracked, whatever the
/// last status said — so the signal hides on the first fix, not when the
/// trip merely becomes active (a trip can be active while its driver app
/// still has no permission at all).
bool shouldShowLocationPermissionProblem(
  DriverTrackingStatus status, {
  required bool hasLivePosition,
}) => status.isPermissionProblem && !hasLivePosition;

/// The re-enable steps for a web permission the browser has stopped
/// prompting for, in the app's language.
String webLocationPermissionInstructions(BuildContext context) => const S(
  'Location is blocked for this site. Tap the lock icon in the address '
      'bar, open Site settings, set Location to Allow, then tap Start trip '
      'again.',
  'الموقع محظور للموقع ده. دوس على أيقونة القفل في شريط العنوان، وافتح '
      'إعدادات الموقع، وخلي «الموقع» سماح، وبعدين دوس «ابدأ الرحلة» تاني.',
  fr:
      'La localisation est bloquée pour ce site. Touchez l’icône de '
      'cadenas dans la barre d’adresse, ouvrez les paramètres du site, '
      'autorisez la localisation, puis touchez « Démarrer le trajet ».',
  es:
      'La ubicación está bloqueada para este sitio. Toca el icono del '
      'candado en la barra de direcciones, abre la configuración del '
      'sitio, permite la ubicación y vuelve a tocar «Iniciar viaje».',
).of(context);

/// Shows the web re-enable instructions as a dialog the driver must
/// dismiss — a snackbar would bury steps the driver has to follow on
/// another surface, and its "Open settings" action would throw on the web.
Future<void> showWebLocationPermissionInstructions(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(
        const S(
          'Location is blocked',
          'الموقع محظور',
          fr: 'Localisation bloquée',
          es: 'Ubicación bloqueada',
        ).of(dialogContext),
      ),
      content: Text(webLocationPermissionInstructions(dialogContext)),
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
}

/// Opens the settings screen that fixes [status] on mobile, or the
/// browser instructions on the web — the one place both snackbar call
/// sites (trip list, trip detail page) get this from, so neither can
/// offer a button that throws UnsupportedError on the web.
Future<void> openLocationRecovery(
  BuildContext context,
  DriverTrackingStatus status,
) async {
  if (trackingStatusNeedsBrowserInstructions(status)) {
    await showWebLocationPermissionInstructions(context);
    return;
  }
  if (status == DriverTrackingStatus.locationServiceDisabled) {
    await Geolocator.openLocationSettings();
  } else {
    await Geolocator.openAppSettings();
  }
}
