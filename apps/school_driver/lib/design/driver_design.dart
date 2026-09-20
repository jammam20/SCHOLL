/// The driver app's own design layer, built **on top of** the shared
/// tokens in `school_shared` rather than beside them — every colour,
/// spacing step and radius below still resolves to `AppColorTokens` /
/// `AppSpacing` / `AppRadius`, so the four apps stay one family and the
/// shared theme, localization and dark-mode plumbing keep working
/// unchanged.
///
/// What this layer adds is the part that is specific to *this* audience: a
/// driver holding a phone in one hand, in a moving vehicle, in daylight,
/// who needs to answer "what do I do next" in one glance and act on it
/// without aiming. That means bigger hit targets than a desk app would
/// use, fewer things competing for attention at once, and status that is
/// legible by colour *and* shape *and* words rather than any one of them.
library;

export 'driver_tokens.dart';
export 'widgets/driver_action_bar.dart';
export 'widgets/driver_alert_banner.dart';
export 'widgets/driver_choice_row.dart';
export 'widgets/driver_metric.dart';
export 'widgets/driver_primary_action.dart';
export 'widgets/driver_progress_track.dart';
export 'widgets/driver_section.dart';
export 'widgets/driver_status_pill.dart';
export 'widgets/driver_surface.dart';
