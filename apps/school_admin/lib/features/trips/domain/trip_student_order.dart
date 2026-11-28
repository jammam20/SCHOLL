import 'package:school_shared/school_shared.dart';

/// The order the admin trip detail page lists a route's students in
/// (27 November test, note 22):
///
/// * the trip's own `stopOrder` first, when one exists — the order the
///   driver is actually driving, so the admin reads the same sequence;
/// * anyone outside that order (a trip that hasn't started yet, so no
///   order was computed) after them, in name order.
///
/// The input list is never mutated — the page streams it live, and sorting
/// it in place would reorder the stream's own list under it.
List<Student> orderStudentsForTrip(
  List<Student> students,
  List<String> stopOrder,
) {
  final orderIndex = <String, int>{
    for (var i = 0; i < stopOrder.length; i++) stopOrder[i]: i,
  };
  final ordered = [...students];
  ordered.sort((a, b) {
    final ai = orderIndex[a.id] ?? stopOrder.length;
    final bi = orderIndex[b.id] ?? stopOrder.length;
    if (ai != bi) return ai.compareTo(bi);
    return a.name.compareTo(b.name);
  });
  return ordered;
}
