import 'package:school_shared/school_shared.dart';

/// Which stop list the trip detail page shows for a trip in [status]
/// (27 November test, notes 21 and 24):
///
/// * [TripDetailStopOrderMode.planned] — scheduled: no stop order exists
///   yet (it is computed when the trip starts), so the page shows the
///   route's planned students and pickup points instead of an empty page.
/// * [TripDetailStopOrderMode.live] — starting/active/paused/emergency:
///   the computed order with its Board/Drop actions.
/// * [TripDetailStopOrderMode.readOnly] — completed/cancelled: the same
///   order and map as a finished record, with no actions left to take.
enum TripDetailStopOrderMode { planned, live, readOnly }

TripDetailStopOrderMode tripDetailStopOrderMode(TripStatus status) =>
    switch (status) {
      TripStatus.scheduled => TripDetailStopOrderMode.planned,
      TripStatus.starting ||
      TripStatus.active ||
      TripStatus.paused ||
      TripStatus.emergency => TripDetailStopOrderMode.live,
      TripStatus.completed ||
      TripStatus.cancelled => TripDetailStopOrderMode.readOnly,
    };
