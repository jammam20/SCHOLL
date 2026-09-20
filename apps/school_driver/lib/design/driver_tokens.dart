import 'package:flutter/material.dart';
import 'package:school_shared/school_shared.dart';

/// Sizing rules this app applies on top of the shared spacing scale.
///
/// These are deliberately larger than the shared defaults. A driver is
/// aiming at a phone that is moving, often without looking straight at it,
/// so a control that is merely "big enough" on a desk is not big enough
/// here — 56dp is the floor for anything routine, 72dp for the one action
/// the screen exists to make easy.
class DriverSizes {
  DriverSizes._();

  /// Minimum height for any control a driver taps while a trip is running.
  static const tapTarget = 56.0;

  /// The single most important control on a screen — "Start trip", "Board",
  /// "Complete". Tall enough to hit without aiming.
  static const primaryAction = 72.0;

  /// Per-student row height in the stop list. Comfortable enough that two
  /// adjacent students can't be confused for one another mid-glance.
  static const listRow = 64.0;

  /// Icon inside a status pill or a metric tile.
  static const statusIcon = 20.0;

  /// The leading status/identity square used on cards.
  static const avatar = 52.0;
}

/// Black or white on [background], whichever a driver can actually read.
///
/// Every filled control in this app used to hardcode white, which is right
/// in light mode — the shared status colours are dark there — and wrong in
/// dark mode, where the same tokens are deliberately *light* so they carry
/// on a near-black page. White on dark-mode success green
/// (`0xFF5FBF8A`) is about 2.2:1, well under the 4.5:1 floor; near-black on
/// it is about 9:1. Rather than keeping two hardcoded lists in step, this
/// compares the WCAG contrast of both candidates and returns the winner, so
/// a filled button stays legible under any tone the caller passes and in
/// either theme.
Color driverForegroundOn(Color background) {
  const dark = Color(0xFF12161C);
  final luminance = background.computeLuminance();
  final againstWhite = 1.05 / (luminance + 0.05);
  final againstDark = (luminance + 0.05) / (dark.computeLuminance() + 0.05);
  return againstDark >= againstWhite ? dark : Colors.white;
}

/// How long this app's own transitions run. Values are intentionally short:
/// an animation a driver has to *wait out* is an animation that delays a
/// safety-relevant action, so these communicate a change and get out of the
/// way. Every one of them collapses to zero under
/// `MediaQuery.disableAnimations` — see [DriverMotion.of].
class DriverDurations {
  DriverDurations._();

  /// A status or count changing in place.
  static const statusChange = Duration(milliseconds: 220);

  /// A row committing to a new state (boarded, dropped off).
  static const rowCommit = Duration(milliseconds: 260);

  /// Progress bars and counters catching up to a new value.
  static const progress = Duration(milliseconds: 420);

  /// A whole page sliding — the onboarding walkthrough. Longer than the
  /// in-place changes above because the eye has to follow the movement, and
  /// it is the one animation here that is not on a driver's critical path.
  static const pageChange = Duration(milliseconds: 300);
}

/// Resolves this app's animation durations against the platform's
/// reduced-motion setting, so every animated widget in the driver app asks
/// one place rather than each re-checking `MediaQuery`.
class DriverMotion {
  const DriverMotion._(this._reduced);

  factory DriverMotion.of(BuildContext context) =>
      DriverMotion._(MediaQuery.of(context).disableAnimations);

  final bool _reduced;

  bool get isReduced => _reduced;

  Duration call(Duration duration) => _reduced ? Duration.zero : duration;

  Curve get curve => _reduced ? Curves.linear : Curves.easeOutCubic;
}

/// What a trip's status means *to the driver holding the phone* — not what
/// it means in the data model.
///
/// [StatusTone] alone answers "is this good or bad"; this answers "is this
/// mine to act on right now", which is the question the home screen is
/// actually sorting and styling by.
enum DriverUrgency {
  /// Demands attention before anything else on screen.
  critical,

  /// Happening now; the driver is operating it.
  live,

  /// Coming up, nothing to do this second.
  upcoming,

  /// Finished. Kept visible as a record, styled to recede.
  settled,
}

extension DriverUrgencyX on DriverUrgency {
  static DriverUrgency ofTrip(TripStatus status) => switch (status) {
    TripStatus.emergency => DriverUrgency.critical,
    TripStatus.active ||
    TripStatus.starting ||
    TripStatus.paused => DriverUrgency.live,
    TripStatus.scheduled => DriverUrgency.upcoming,
    TripStatus.completed || TripStatus.cancelled => DriverUrgency.settled,
  };

  /// The accent this urgency paints with. Deliberately routed through the
  /// shared semantic tokens so dark mode and the brand stay consistent.
  Color color(AppColorTokens colors) => switch (this) {
    DriverUrgency.critical => colors.emergency,
    DriverUrgency.live => colors.info,
    DriverUrgency.upcoming => colors.warning,
    DriverUrgency.settled => colors.textMuted,
  };

  /// Whether a card in this state should pull the eye (raised, accented
  /// border) or sit quietly in the list.
  bool get isProminent =>
      this == DriverUrgency.critical || this == DriverUrgency.live;
}

/// Where a student is in today's ride. Drawn from the same three facts the
/// stop list already derives everything else from, and mapped to one tone
/// each so the three states are never told apart by position alone.
enum RidershipState { pending, aboard, droppedOff, absent }

extension RidershipStateX on RidershipState {
  StatusTone get tone => switch (this) {
    RidershipState.pending => StatusTone.warning,
    RidershipState.aboard => StatusTone.success,
    RidershipState.droppedOff => StatusTone.info,
    RidershipState.absent => StatusTone.neutral,
  };

  IconData get icon => switch (this) {
    RidershipState.pending => Icons.schedule_rounded,
    RidershipState.aboard => Icons.check_circle_rounded,
    RidershipState.droppedOff => Icons.home_rounded,
    RidershipState.absent => Icons.event_busy_rounded,
  };

  String label(BuildContext context) => switch (this) {
    RidershipState.pending => const S(
      'Waiting',
      'قيد الانتظار',
      fr: 'En attente',
      es: 'Esperando',
    ).of(context),
    RidershipState.aboard => const S(
      'On board',
      'تم الصعود',
      fr: 'À bord',
      es: 'A bordo',
    ).of(context),
    RidershipState.droppedOff => const S(
      'Dropped off',
      'تم الإنزال',
      fr: 'Déposé',
      es: 'Entregado',
    ).of(context),
    RidershipState.absent => const S(
      'Absent',
      'غايب',
      fr: 'Absent',
      es: 'Ausente',
    ).of(context),
  };
}
