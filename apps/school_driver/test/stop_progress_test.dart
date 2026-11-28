import 'package:flutter_test/flutter_test.dart';
import 'package:school_driver/features/trips/domain/stop_progress.dart';
import 'package:school_shared/school_shared.dart';

void main() {
  const schoolStopId = '__school__';
  const order = ['student-1', 'student-2', 'student-3', schoolStopId];

  test('nothing boarded yet: current stop is the first one, all else remaining', () {
    final progress = computeStopProgress(
      order: order,
      boardedStudents: {},
      schoolStopId: schoolStopId,
    );

    expect(progress.completedStopIds, isEmpty);
    expect(progress.currentStopId, 'student-1');
    expect(progress.nextStopId, 'student-2');
    expect(progress.remainingStopIds, order);
  });

  test('some boarded: completed/current/remaining reflect it correctly', () {
    final progress = computeStopProgress(
      order: order,
      boardedStudents: {'student-1', 'student-2'},
      schoolStopId: schoolStopId,
    );

    expect(progress.completedStopIds, ['student-1', 'student-2']);
    expect(progress.currentStopId, 'student-3');
    expect(progress.nextStopId, schoolStopId);
    expect(progress.remainingStopIds, ['student-3', schoolStopId]);
  });

  test('the school stop is never marked completed by boardedStudents alone', () {
    final progress = computeStopProgress(
      order: order,
      boardedStudents: {'student-1', 'student-2', 'student-3', schoolStopId},
      schoolStopId: schoolStopId,
    );

    // Even if something odd got into boardedStudents under the school's
    // sentinel id, the school stop itself only ever comes from the trip
    // being completed — not from this field.
    expect(progress.completedStopIds, ['student-1', 'student-2', 'student-3']);
    expect(progress.currentStopId, schoolStopId);
  });

  test('everything boarded except the school stop still leaves it current', () {
    final progress = computeStopProgress(
      order: order,
      boardedStudents: {'student-1', 'student-2', 'student-3'},
      schoolStopId: schoolStopId,
    );

    expect(progress.currentStopId, schoolStopId);
    expect(progress.nextStopId, isNull);
  });

  // Regression test for a real crash/mislabel found during live QA: a
  // return trip's order has school FIRST (boarded there, dropped off at
  // home), not last. The school-is-always-remaining assumption above
  // previously ignored that, leaving school stuck as `currentStopId`
  // forever — which the driver app showed as "Next stop: School" even
  // once the bus was already moving toward the student's home stop, and
  // fed a stale index into the reorder dropdown that crashed it.
  //
  // Note 5 sharpens this further: on a return trip boarding is NOT
  // progress — every child boards at the school before the bus moves.
  // Only dropping a child off at home advances the stops, so a return
  // trip with everyone boarded still has every drop-off ahead of it.
  group('return trip (school first)', () {
    const returnOrder = [schoolStopId, 'student-1', 'student-2'];

    test('school is reached immediately; the first student is current', () {
      final progress = computeStopProgress(
        order: returnOrder,
        boardedStudents: {},
        schoolStopId: schoolStopId,
        direction: TripDirection.returnTrip,
      );

      expect(progress.completedStopIds, [schoolStopId]);
      expect(progress.currentStopId, 'student-1');
      expect(progress.nextStopId, 'student-2');
      expect(progress.remainingStopIds, ['student-1', 'student-2']);
    });

    test('boarding on a return trip does not advance the stops', () {
      final progress = computeStopProgress(
        order: returnOrder,
        boardedStudents: {'student-1', 'student-2'},
        schoolStopId: schoolStopId,
        direction: TripDirection.returnTrip,
      );

      // Everyone is aboard and nobody has been dropped off yet: the
      // first drop-off is still the current stop, not "every stop done".
      expect(progress.completedStopIds, [schoolStopId]);
      expect(progress.currentStopId, 'student-1');
      expect(progress.nextStopId, 'student-2');
      expect(progress.remainingStopIds, ['student-1', 'student-2']);
    });

    test('dropping off on a return trip advances past school correctly', () {
      final progress = computeStopProgress(
        order: returnOrder,
        boardedStudents: {'student-1', 'student-2'},
        droppedOffStudents: {'student-1'},
        schoolStopId: schoolStopId,
        direction: TripDirection.returnTrip,
      );

      expect(progress.completedStopIds, [schoolStopId, 'student-1']);
      expect(progress.currentStopId, 'student-2');
      expect(progress.nextStopId, isNull);
    });

    test('all dropped off on a return trip leaves no current stop', () {
      final progress = computeStopProgress(
        order: returnOrder,
        boardedStudents: {'student-1', 'student-2'},
        droppedOffStudents: {'student-1', 'student-2'},
        schoolStopId: schoolStopId,
        direction: TripDirection.returnTrip,
      );

      expect(progress.completedStopIds, [
        schoolStopId,
        'student-1',
        'student-2',
      ]);
      expect(progress.currentStopId, isNull);
      expect(progress.nextStopId, isNull);
      expect(progress.remainingStopIds, isEmpty);
    });
  });

  test('an empty order reports no current stop', () {
    final progress = computeStopProgress(
      order: const [],
      boardedStudents: const {},
      schoolStopId: schoolStopId,
    );

    expect(progress.currentStopId, isNull);
    expect(progress.completedStopIds, isEmpty);
    expect(progress.remainingStopIds, isEmpty);
  });
}
