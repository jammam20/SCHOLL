import 'package:school_shared/school_shared.dart';

/// Where a return run's nearest-neighbor search starts from: the bus's
/// last broadcast position when there is one — the run starts wherever
/// the bus actually is — else the school's location, since the run starts
/// at the gate. Null only when neither exists, which is when the caller
/// falls back to the route's own student order (and logs it).
({double latitude, double longitude})? returnTripStartPosition({
  ({double latitude, double longitude})? lastKnownBusPosition,
  ({double latitude, double longitude})? schoolPosition,
}) => lastKnownBusPosition ?? schoolPosition;

/// The pure stop-ordering logic for one trip run, kept free of Firestore,
/// GPS and tracking so it can be unit-tested without Firebase: given the
/// route's students (in route order) and the point the bus starts from,
/// produce the order the bus visits them in.
///
/// Two rules, both from the 27 November test (notes 14 and 15):
///
/// - **One stop, one visit.** Students who share a pickup point ride
///   from the same doorstep, so they board together: the order is
///   computed over *distinct points* first, and students at the same
///   point keep their route order inside it. A plain nearest-neighbor
///   over students splits siblings whenever two of them tie on distance
///   (the 27 November run ordered عمر، يوسف، سارة although عمر وسارة
///   share a point).
/// - **No start point, no optimization.** When the bus has no known
///   position at all ([startPosition] is null) the route's own student
///   order is the order — [usedFallback] says so, so the caller can log
///   it. A silently wrong order is worse than an honestly unoptimized
///   one, and the log is what tells the next test run which case fired.
({List<String> studentOrder, bool usedFallback}) buildStopOrder({
  required List<({String id, double latitude, double longitude})> students,
  ({double latitude, double longitude})? startPosition,
}) {
  if (startPosition == null) {
    return (
      studentOrder: students.map((student) => student.id).toList(),
      // With nobody to order there is nothing to fall back from.
      usedFallback: students.isNotEmpty,
    );
  }
  return (
    studentOrder: nearestNeighborStopOrder(
      startLat: startPosition.latitude,
      startLng: startPosition.longitude,
      students: students,
    ),
    usedFallback: false,
  );
}

/// Nearest-neighbor order through every student, visiting each distinct
/// pickup point once: at every step the closest *point* wins, and every
/// student at that point boards before the bus moves on. Ties between two
/// points at the same distance keep their route order (Dart's sort is
/// stable), so the result is deterministic for the same input.
List<String> nearestNeighborStopOrder({
  required double startLat,
  required double startLng,
  required List<({String id, double latitude, double longitude})> students,
}) {
  final remaining = _groupStudentsByPoint(students).entries.toList();
  final ordered = <String>[];
  var currentLat = startLat;
  var currentLng = startLng;

  double distanceTo(({double latitude, double longitude}) point) =>
      haversineMeters(currentLat, currentLng, point.latitude, point.longitude);

  while (remaining.isNotEmpty) {
    remaining.sort((a, b) => distanceTo(a.key).compareTo(distanceTo(b.key)));
    final nearest = remaining.removeAt(0);
    ordered.addAll(nearest.value);
    currentLat = nearest.key.latitude;
    currentLng = nearest.key.longitude;
  }

  return ordered;
}

/// Groups students by their exact pickup point, keeping each group's
/// route order: one map entry per doorstep, so the search above visits a
/// stop once and boards everyone there together.
Map<({double latitude, double longitude}), List<String>> _groupStudentsByPoint(
  List<({String id, double latitude, double longitude})> students,
) {
  final points = <({double latitude, double longitude}), List<String>>{};
  for (final student in students) {
    final point = (latitude: student.latitude, longitude: student.longitude);
    (points[point] ??= []).add(student.id);
  }
  return points;
}
