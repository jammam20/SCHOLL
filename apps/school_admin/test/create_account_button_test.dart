import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/features/auth/data/firebase_auth_repository.dart';
import 'package:school_admin/features/auth/presentation/cubit/auth_cubit.dart';
import 'package:school_admin/features/auth/presentation/pages/login_page.dart';
import 'package:school_shared/school_shared.dart';

const _delegates = <LocalizationsDelegate<Object>>[
  GlobalMaterialLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
];

Widget _harness(AuthCubit cubit) {
  return MaterialApp(
    supportedLocales: const [Locale('en'), Locale('ar')],
    localizationsDelegates: _delegates,
    theme: buildAppTheme(
      brand: AppBrand.admin,
      brightness: Brightness.light,
      locale: const Locale('en'),
    ),
    home: BlocProvider<AuthCubit>.value(value: cubit, child: const LoginPage()),
  );
}

/// A registration that never touches Firebase: the cubit under test only
/// ever calls [registerAdmin] (and [watchUser]/[fetchCurrentUser] for
/// session restore), so those are the only methods with real behaviour —
/// everything else is an explicit stub.
class _FakeAuthRepository implements FirebaseAuthRepository {
  final userController = StreamController<AppUser?>();

  /// Held open by tests that need registration to stay in flight while a
  /// second tap is attempted; left null, registration completes
  /// immediately.
  Completer<AppUser>? registerGate;

  int registerCalls = 0;

  AppUser get _pendingUser => const AppUser(
    uid: 'user-1',
    schoolId: 'school-1',
    role: UserRole.admin,
    isActive: false,
    approved: false,
    membershipStatus: MembershipStatus.pending,
    name: 'Test Admin',
    email: 'test.admin@jammam.com',
  );

  @override
  Stream<AppUser?> watchUser() => userController.stream;

  @override
  Future<AppUser?> fetchCurrentUser() async => null;

  @override
  Future<void> signIn(String email, String password) async {}

  @override
  Future<AppUser> registerAdmin({
    required String name,
    required String email,
    required String password,
    required String schoolCode,
  }) async {
    registerCalls++;
    final gate = registerGate;
    if (gate != null) return gate.future;
    return _pendingUser;
  }

  @override
  Future<void> signOut() async {}

  @override
  Future<void> sendPasswordResetEmail(String email) async {}
}

void main() {
  group('Create account button (note 17)', () {
    late _FakeAuthRepository repository;
    late AuthCubit cubit;

    /// The cubit and its session subscription MUST be created inside the
    /// test body, not in setUp: a stream subscription made in setUp lives
    /// outside the test's FakeAsync zone, so the session-restore event
    /// never reaches the BlocBuilder during the pumps (the cubit state
    /// still flips, the UI just never rebuilds).
    Future<void> pumpSignedOutForm(WidgetTester tester) async {
      repository = _FakeAuthRepository();
      cubit = AuthCubit(repository);
      cubit.start();
      addTearDown(cubit.close);
      addTearDown(repository.userController.close);

      await tester.pumpWidget(_harness(cubit));
      // Session restore reports no signed-in user, so the form renders
      // with its button idle — no spinner before any tap. Two pumps: the
      // first delivers the stream event and emits AuthSignedOut, the
      // second renders it (the initial AuthLoading state spins the
      // button until session restore answers).
      repository.userController.add(null);
      await tester.pump();
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
    }

    Future<void> openRegistrationForm(WidgetTester tester) async {
      await tester.tap(find.text("Register my school's account"));
      await tester.pump();
      final fields = find.byType(TextFormField);
      expect(fields, findsNWidgets(4));
      await tester.enterText(fields.at(0), 'Test Admin');
      await tester.enterText(fields.at(1), 'JAM2711');
      await tester.enterText(fields.at(2), 'test.admin@jammam.com');
      await tester.enterText(fields.at(3), 'Password123');
      await tester.pump();
    }

    testWidgets('should show a spinner on the first frame after tapping Create '
        'account', (tester) async {
      await pumpSignedOutForm(tester);
      await openRegistrationForm(tester);
      repository.registerGate = Completer<AppUser>();

      // The registration form is taller than the 600px test surface,
      // so scroll the button into view first — otherwise the tap
      // lands outside the render tree and never reaches the button.
      await tester.ensureVisible(find.text('Create account'));
      await tester.pump();
      await tester.tap(find.text('Create account'));
      await tester.pump();

      // The label is replaced by the spinner immediately — the button
      // never sits looking idle while registration runs (note 17).
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Create account'), findsNothing);
      expect(repository.registerCalls, 1);

      repository.registerGate!.complete(repository._pendingUser);
      await tester.pump();
      expect(find.text('Waiting for approval'), findsOneWidget);
      expect(repository.registerCalls, 1);
    });

    testWidgets('should ignore a second tap while registration is in flight', (
      tester,
    ) async {
      await pumpSignedOutForm(tester);
      await openRegistrationForm(tester);
      repository.registerGate = Completer<AppUser>();

      // The registration form is taller than the 600px test surface,
      // so scroll the button into view first — otherwise the tap
      // lands outside the render tree and never reaches the button.
      await tester.ensureVisible(find.text('Create account'));
      await tester.pump();
      await tester.tap(find.text('Create account'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // The button is disabled while loading, so this tap reaches
      // nothing — no second registration is started.
      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      expect(repository.registerCalls, 1);

      repository.registerGate!.complete(repository._pendingUser);
      await tester.pump();
      expect(find.text('Waiting for approval'), findsOneWidget);
      expect(repository.registerCalls, 1);
    });
  });
}
