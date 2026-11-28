import 'package:school_shared/school_shared.dart';
import 'package:test/test.dart';

void main() {
  group('IncidentSeverity (note 29)', () {
    test('should round-trip every value through its wire string', () {
      for (final severity in IncidentSeverity.values) {
        expect(IncidentSeverityX.tryParse(severity.value), severity);
      }
    });

    test('should reject unknown and non-string values', () {
      expect(IncidentSeverityX.tryParse('critical'), isNull);
      expect(IncidentSeverityX.tryParse(null), isNull);
      expect(IncidentSeverityX.tryParse(2), isNull);
    });

    test('should read severity from a report document', () {
      final incident = SchoolIncident.fromMap('incident-1', {
        'schoolId': 'school-1',
        'type': 'accident',
        'status': 'reported',
        'severity': 'high',
        'createdAt': DateTime(2026, 11, 27, 23, 5),
      });
      expect(incident.severity, IncidentSeverity.high);
    });

    test('should default to medium for reports filed before the field', () {
      final incident = SchoolIncident.fromMap('incident-1', {
        'schoolId': 'school-1',
        'type': 'route_blocked',
        'status': 'reported',
        'createdAt': DateTime(2026, 11, 27, 23, 5),
      });
      expect(incident.severity, IncidentSeverity.medium);
    });

    test('should default to medium for an unknown severity value', () {
      final incident = SchoolIncident.fromMap('incident-1', {
        'schoolId': 'school-1',
        'type': 'other',
        'status': 'reported',
        'severity': 'critical',
        'createdAt': DateTime(2026, 11, 27, 23, 5),
      });
      expect(incident.severity, IncidentSeverity.medium);
    });
  });

  group('isTripLikelyDelayed (note 26)', () {
    final scheduledAt = DateTime(2026, 11, 27, 21, 18);

    test('should flag a scheduled trip 48 minutes past its time', () {
      expect(
        isTripLikelyDelayed(
          status: TripStatus.scheduled,
          scheduledAt: scheduledAt,
          now: DateTime(2026, 11, 27, 22, 6),
        ),
        isTrue,
      );
    });

    test('should not flag a scheduled trip inside the grace period', () {
      expect(
        isTripLikelyDelayed(
          status: TripStatus.scheduled,
          scheduledAt: scheduledAt,
          now: DateTime(2026, 11, 27, 21, 27),
        ),
        isFalse,
      );
    });

    test('should not flag exactly at the grace boundary', () {
      expect(
        isTripLikelyDelayed(
          status: TripStatus.scheduled,
          scheduledAt: scheduledAt,
          now: DateTime(2026, 11, 27, 21, 28),
        ),
        isFalse,
      );
    });

    test('should not flag a scheduled trip whose time has not come', () {
      expect(
        isTripLikelyDelayed(
          status: TripStatus.scheduled,
          scheduledAt: scheduledAt,
          now: DateTime(2026, 11, 27, 21, 0),
        ),
        isFalse,
      );
    });

    test('should never flag a trip that already started or finished', () {
      for (final status in TripStatus.values) {
        if (status == TripStatus.scheduled) continue;
        expect(
          isTripLikelyDelayed(
            status: status,
            scheduledAt: scheduledAt,
            now: DateTime(2026, 11, 28, 9, 0),
          ),
          isFalse,
          reason: '$status must never read as late',
        );
      }
    });
  });
}
