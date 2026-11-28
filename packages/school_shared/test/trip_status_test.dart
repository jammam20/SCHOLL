import 'package:school_shared/school_shared.dart';
import 'package:test/test.dart';

void main() {
  group('TripStatus.canTransitionTo', () {
    test('scheduled can start or be cancelled', () {
      expect(TripStatus.scheduled.canTransitionTo(TripStatus.starting), isTrue);
      expect(
        TripStatus.scheduled.canTransitionTo(TripStatus.cancelled),
        isTrue,
      );
    });

    test('scheduled cannot jump straight to active or completed', () {
      expect(TripStatus.scheduled.canTransitionTo(TripStatus.active), isFalse);
      expect(
        TripStatus.scheduled.canTransitionTo(TripStatus.completed),
        isFalse,
      );
    });

    test('starting can only become active or cancelled', () {
      expect(TripStatus.starting.canTransitionTo(TripStatus.active), isTrue);
      expect(TripStatus.starting.canTransitionTo(TripStatus.cancelled), isTrue);
      expect(TripStatus.starting.canTransitionTo(TripStatus.paused), isFalse);
    });

    test('active can pause, complete, or raise an emergency', () {
      expect(TripStatus.active.canTransitionTo(TripStatus.paused), isTrue);
      expect(TripStatus.active.canTransitionTo(TripStatus.completed), isTrue);
      expect(TripStatus.active.canTransitionTo(TripStatus.emergency), isTrue);
    });

    test('cannot complete a trip that has not started', () {
      expect(
        TripStatus.scheduled.canTransitionTo(TripStatus.completed),
        isFalse,
      );
      expect(
        TripStatus.starting.canTransitionTo(TripStatus.completed),
        isFalse,
      );
    });

    test('cannot resume (go active) a trip that is not paused', () {
      expect(TripStatus.scheduled.canTransitionTo(TripStatus.active), isFalse);
      expect(TripStatus.completed.canTransitionTo(TripStatus.active), isFalse);
    });

    test('paused can resume, be cancelled, or escalate to emergency', () {
      expect(TripStatus.paused.canTransitionTo(TripStatus.active), isTrue);
      expect(TripStatus.paused.canTransitionTo(TripStatus.cancelled), isTrue);
      expect(TripStatus.paused.canTransitionTo(TripStatus.emergency), isTrue);
    });

    test('emergency can return to active/paused (admin resolve) or end', () {
      expect(TripStatus.emergency.canTransitionTo(TripStatus.active), isTrue);
      expect(TripStatus.emergency.canTransitionTo(TripStatus.paused), isTrue);
      expect(
        TripStatus.emergency.canTransitionTo(TripStatus.completed),
        isTrue,
      );
      expect(
        TripStatus.emergency.canTransitionTo(TripStatus.cancelled),
        isTrue,
      );
      expect(
        TripStatus.emergency.canTransitionTo(TripStatus.scheduled),
        isFalse,
      );
      expect(
        TripStatus.emergency.canTransitionTo(TripStatus.starting),
        isFalse,
      );
      expect(
        TripStatus.emergency.canTransitionTo(TripStatus.emergency),
        isFalse,
      );
    });

    test(
      'the transition table is exactly the documented set — no more, no less',
      () {
        const allowed = <TripStatus, Set<TripStatus>>{
          TripStatus.scheduled: {TripStatus.starting, TripStatus.cancelled},
          TripStatus.starting: {TripStatus.active, TripStatus.cancelled},
          TripStatus.active: {
            TripStatus.paused,
            TripStatus.completed,
            TripStatus.emergency,
          },
          TripStatus.paused: {
            TripStatus.active,
            TripStatus.cancelled,
            TripStatus.emergency,
          },
          // The admin-only exits: resolving an emergency returns the trip
          // to the status it had before the emergency (active or paused).
          // The "admin-only" half lives in firestore.rules, not here.
          TripStatus.emergency: {
            TripStatus.active,
            TripStatus.paused,
            TripStatus.completed,
            TripStatus.cancelled,
          },
          TripStatus.completed: {},
          TripStatus.cancelled: {},
        };
        for (final from in TripStatus.values) {
          for (final to in TripStatus.values) {
            expect(
              from.canTransitionTo(to),
              allowed[from]!.contains(to),
              reason: '$from -> $to',
            );
          }
        }
      },
    );

    test(
      'a completed trip cannot transition anywhere, including restarting',
      () {
        for (final next in TripStatus.values) {
          expect(TripStatus.completed.canTransitionTo(next), isFalse);
        }
      },
    );

    test(
      'a cancelled trip cannot transition anywhere, including restarting',
      () {
        for (final next in TripStatus.values) {
          expect(TripStatus.cancelled.canTransitionTo(next), isFalse);
        }
      },
    );
  });
}
