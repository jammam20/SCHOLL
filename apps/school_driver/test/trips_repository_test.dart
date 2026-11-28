import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_driver/features/trips/data/trips_repository.dart';
import 'package:school_shared/school_shared.dart';

void main() {
  group('TripsRepository.timestampExtrasForActivation (note 35)', () {
    test('should stamp startedAt when a trip goes active without one', () {
      final extras = TripsRepository.timestampExtrasForActivation(
        status: TripStatus.active,
        hasStartedAt: false,
      );

      expect(extras, hasLength(1));
      expect(extras['startedAt'], isA<FieldValue>());
    });

    test('should not stamp when the trip already has a startedAt', () {
      expect(
        TripsRepository.timestampExtrasForActivation(
          status: TripStatus.active,
          hasStartedAt: true,
        ),
        isEmpty,
      );
    });

    test('should not stamp when the caller supplies its own startedAt', () {
      // The Start tap passes its own timestamp; stamping again would
      // overwrite the real start time with the transaction's time.
      expect(
        TripsRepository.timestampExtrasForActivation(
          status: TripStatus.active,
          hasStartedAt: false,
          extra: {'startedAt': FieldValue.serverTimestamp()},
        ),
        isEmpty,
      );
    });

    test('should not stamp for any other status', () {
      for (final status in TripStatus.values) {
        if (status == TripStatus.active) continue;
        expect(
          TripsRepository.timestampExtrasForActivation(
            status: status,
            hasStartedAt: false,
          ),
          isEmpty,
          reason: '$status should not stamp startedAt',
        );
      }
    });
  });
}
