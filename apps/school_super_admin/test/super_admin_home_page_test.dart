import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_shared/school_shared.dart';
import 'package:school_super_admin/features/audit/data/audit_log_repository.dart';
import 'package:school_super_admin/features/super_admin/data/super_admin_repository.dart';
import 'package:school_super_admin/features/super_admin/presentation/super_admin_home_page.dart';

// The hand-rolled fakes below follow the project's no-mocktail style (see
// the driver app's trips_bloc_busy_actions_test.dart): only the members the
// page under test actually touches are implemented, everything else is a
// stub that fails loudly if reached.

class _FakeFirestore extends Fake implements FirebaseFirestore {}

class _FakeAuditLog extends Fake implements AuditLogRepository {}

class _FakeSnapshotMetadata implements SnapshotMetadata {
  @override
  bool get hasPendingWrites => false;

  @override
  bool get isFromCache => false;
}

// ignore: subtype_of_sealed_class
class _FakeDoc implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _FakeDoc(this.id, this._data);

  @override
  final String id;

  final Map<String, dynamic> _data;

  @override
  Map<String, dynamic> data() => _data;

  @override
  bool get exists => true;

  @override
  dynamic get(Object field) => _data[field.toString()];

  @override
  dynamic operator [](Object field) => _data[field.toString()];

  @override
  SnapshotMetadata get metadata => _FakeSnapshotMetadata();

  @override
  DocumentReference<Map<String, dynamic>> get reference =>
      throw UnimplementedError('Not needed by the super admin page');
}

class _FakeQuerySnapshot implements QuerySnapshot<Map<String, dynamic>> {
  _FakeQuerySnapshot(this.docs);

  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;

  @override
  List<DocumentChange<Map<String, dynamic>>> get docChanges => const [];

  @override
  SnapshotMetadata get metadata => _FakeSnapshotMetadata();

  @override
  int get size => docs.length;
}

QueryDocumentSnapshot<Map<String, dynamic>> _doc(
  String id,
  Map<String, dynamic> data,
) => _FakeDoc(id, data);

/// A repository that never touches Firebase: the page under test only ever
/// calls [watchSchools], [watchPendingAdmins], [watchApprovedAdmins] and
/// [createSchool], so those are the only methods with real behaviour.
class _FakeSuperAdminRepository extends SuperAdminRepository {
  _FakeSuperAdminRepository()
    : super(firestore: _FakeFirestore(), auditLog: _FakeAuditLog());

  List<QueryDocumentSnapshot<Map<String, dynamic>>> schools = const [];
  List<QueryDocumentSnapshot<Map<String, dynamic>>> approvedAdmins =
      const [];
  Object? createError;
  int createCalls = 0;

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> watchSchools() =>
      Stream.value(_FakeQuerySnapshot(schools));

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> watchPendingAdmins() =>
      Stream.value(_FakeQuerySnapshot(const []));

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> watchApprovedAdmins() =>
      Stream.value(_FakeQuerySnapshot(approvedAdmins));

  @override
  Future<void> createSchool({
    required String name,
    required String code,
  }) async {
    createCalls++;
    if (createError != null) throw createError!;
  }
}

Widget _harness(_FakeSuperAdminRepository repository) {
  return MaterialApp(
    supportedLocales: const [Locale('en'), Locale('ar')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: buildAppTheme(
      brand: AppBrand.superAdmin,
      brightness: Brightness.light,
      locale: const Locale('en'),
    ),
    home: SuperAdminHomePage(
      name: 'Test',
      onSignOut: () {},
      repository: repository,
    ),
  );
}

Future<void> _openCreateSchoolDialog(WidgetTester tester) async {
  await tester.tap(find.text('Schools'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('School'));
  await tester.pumpAndSettle();
  // The dialog title 'Add school' also labels the empty-state action
  // underneath, so the dialog's own field label is the opener's proof.
  expect(find.text('School name'), findsOneWidget);
}

Future<void> _fillAndSubmit(
  WidgetTester tester, {
  required String name,
  required String code,
}) async {
  final fields = find.byType(TextField);
  expect(fields, findsNWidgets(2));
  await tester.enterText(fields.at(0), name);
  await tester.enterText(fields.at(1), code);
  await tester.pump();
  await tester.tap(find.text('Create'));
  await tester.pumpAndSettle();
}

void main() {
  group('Super admin home page (notes 16, 20, 32)', () {
    testWidgets('should show a success message after creating a school '
        '(note 16)', (tester) async {
      final repository = _FakeSuperAdminRepository();
      await tester.pumpWidget(_harness(repository));
      await tester.pumpAndSettle();

      await _openCreateSchoolDialog(tester);
      await _fillAndSubmit(tester, name: 'Test School', code: 'TEST1');

      expect(repository.createCalls, 1);
      expect(find.text('School created.'), findsOneWidget);
    });

    testWidgets('should say the code is already used when a duplicate '
        'join code is rejected (note 20)', (tester) async {
      final repository = _FakeSuperAdminRepository()
        ..createError = const SchoolCodeTakenException('JAM2711');
      await tester.pumpWidget(_harness(repository));
      await tester.pumpAndSettle();

      await _openCreateSchoolDialog(tester);
      await _fillAndSubmit(tester, name: 'Copy School', code: 'JAM2711');

      expect(repository.createCalls, 1);
      expect(find.textContaining('already used'), findsOneWidget);
      expect(find.textContaining('JAM2711'), findsOneWidget);
    });

    testWidgets('should focus the school-name field as soon as the dialog '
        'opens (note 28)', (tester) async {
      final repository = _FakeSuperAdminRepository();
      await tester.pumpWidget(_harness(repository));
      await tester.pumpAndSettle();

      await _openCreateSchoolDialog(tester);

      final nameField = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(nameField.focusNode.hasFocus, isTrue);
    });

    testWidgets('should show each school\'s document id on its card '
        '(note 32)', (tester) async {
      final repository = _FakeSuperAdminRepository()
        ..schools = [
          _doc('school-abc', {
            'name': 'Test School',
            'code': 'TEST1',
            'isActive': true,
          }),
        ];
      await tester.pumpWidget(_harness(repository));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Schools'));
      await tester.pumpAndSettle();

      expect(find.text('Test School'), findsOneWidget);
      expect(find.textContaining('school-abc'), findsOneWidget);
    });

    testWidgets('should list approved admins separately from pending '
        'requests (note 32)', (tester) async {
      final repository = _FakeSuperAdminRepository()
        ..schools = [
          _doc('school-abc', {
            'name': 'Test School',
            'code': 'TEST1',
            'isActive': true,
          }),
        ]
        ..approvedAdmins = [
          _doc('uid-1', {
            'displayName': 'Admin One',
            'email': 'admin.one@school.test',
            'schoolId': 'school-abc',
          }),
        ];
      await tester.pumpWidget(_harness(repository));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Admins'));
      await tester.pumpAndSettle();

      expect(find.text('Admin One'), findsOneWidget);
      expect(find.text('admin.one@school.test'), findsOneWidget);
      expect(find.textContaining('Test School'), findsOneWidget);
      expect(find.text('Approved'), findsOneWidget);

      // The pending tab is a different list: with no pending requests it
      // is empty while the approved admin above is still listed.
      await tester.tap(find.text('Requests'));
      await tester.pumpAndSettle();
      expect(find.text('No pending admin requests.'), findsOneWidget);
      expect(find.text('Admin One'), findsNothing);
    });
  });
}
