import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/features/trips/domain/trip_student_order.dart';
import 'package:school_shared/school_shared.dart';

Student _student(String id, String name) => Student(
  id: id,
  schoolId: 'school-1',
  name: name,
  isActive: true,
  parentIds: const [],
  routeId: 'route-1',
);

void main() {
  group('orderStudentsForTrip (note 22)', () {
    test('should follow the trip stop order when one exists', () {
      final students = [
        _student('s1', 'Ali'),
        _student('s2', 'Basma'),
        _student('s3', 'Cairo'),
      ];
      final ordered = orderStudentsForTrip(students, ['s3', 's1', 's2']);
      expect(ordered.map((student) => student.id).toList(), ['s3', 's1', 's2']);
    });

    test('should put students outside the order after it, in name order', () {
      final students = [
        _student('s1', 'Ziad'),
        _student('s2', 'Basma'),
        _student('s3', 'Cairo'),
      ];
      final ordered = orderStudentsForTrip(students, ['s2']);
      expect(ordered.map((student) => student.id).toList(), ['s2', 's3', 's1']);
    });

    test('should fall back to name order when the trip has not started', () {
      final students = [
        _student('s1', 'Ziad'),
        _student('s2', 'Basma'),
        _student('s3', 'Cairo'),
      ];
      final ordered = orderStudentsForTrip(students, const []);
      expect(ordered.map((student) => student.id).toList(), ['s2', 's3', 's1']);
    });

    test('should not mutate the streamed list', () {
      final students = [_student('s1', 'Ali'), _student('s2', 'Basma')];
      orderStudentsForTrip(students, ['s2', 's1']);
      expect(students.map((student) => student.id).toList(), ['s1', 's2']);
    });
  });
}
