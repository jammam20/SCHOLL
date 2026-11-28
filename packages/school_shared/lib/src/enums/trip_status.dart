enum TripStatus {
  scheduled,
  starting,
  active,
  paused,
  completed,
  cancelled,
  emergency,
}

extension TripStatusX on TripStatus {
  static TripStatus? tryParse(Object? value) {
    if (value is! String) return null;
    for (final status in TripStatus.values) {
      if (status.name == value) return status;
    }
    return null;
  }

  bool canTransitionTo(TripStatus next) => switch (this) {
    TripStatus.scheduled =>
      next == TripStatus.starting || next == TripStatus.cancelled,
    TripStatus.starting =>
      next == TripStatus.active || next == TripStatus.cancelled,
    TripStatus.active =>
      next == TripStatus.paused ||
          next == TripStatus.completed ||
          next == TripStatus.emergency,
    TripStatus.paused =>
      next == TripStatus.active ||
          next == TripStatus.cancelled ||
          next == TripStatus.emergency,
    // An emergency only ever ends by the school resolving it: the
    // `emergency → active/paused` exits are admin-only, enforced in
    // firestore.rules (a driver attempting them gets a 403). The enum
    // itself stays role-blind — it only says which moves exist.
    TripStatus.emergency =>
      next == TripStatus.active ||
          next == TripStatus.paused ||
          next == TripStatus.completed ||
          next == TripStatus.cancelled,
    TripStatus.completed || TripStatus.cancelled => false,
  };
}
