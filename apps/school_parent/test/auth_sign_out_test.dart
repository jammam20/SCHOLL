import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_parent/features/auth/data/firebase_auth_repository.dart';
import 'package:school_parent/features/auth/presentation/cubit/auth_cubit.dart';
import 'package:school_parent/features/auth/presentation/pages/auth_page.dart';
import 'package:school_shared/school_shared.dart';

AppUser _user() => const AppUser(
  uid: 'uid-1',
  schoolId: 'school-1',
  role: UserRole.parent,
  isActive: true,
  approved: true,
  membershipStatus: MembershipStatus.approved,
  name: 'Test Parent',
  email: 'parent@test.com',
);

/// A registration that never touches Firebase. The cubit under test only
/// ever calls [watchCurrentUser], [fetchCurrentUser] and [signOut], so
/// those are the only methods with real behaviour — everything else is an
/// explicit stub.
///
/// The stream is broadcast: sign-out cancels the cubit's subscription and
/// re-subscribes (note 19), so the fake must survive a second listen.
class _FakeAuthRepository implements FirebaseAuthRepository {
  final userController = StreamController<AppUser?>.broadcast();

  /// When set, signing out also fires a stream error — the race the real
  /// Firestore listener produces when the auth token is revoked (note 18).
  bool errorOnSignOut = false;

  int signOutCalls = 0;

  @override
  Stream<AppUser?> watchCurrentUser() => userController.stream;

  @override
  Future<AppUser?> fetchCurrentUser() async => null;

  @override
  Future<void> signIn({
    required String email,
    required String password,
  }) async {}

  @override
  Future<AppUser> registerParent({
    required String name,
    required String email,
    required String password,
    required String schoolCode,
  }) async => _user();

  @override
  Future<void> signOut() async {
    signOutCalls++;
    if (errorOnSignOut) {
      userController.addError(Exception('permission-denied'));
    }
  }

  @override
  Future<void> sendPasswordResetEmail(String email) async {}
}

Widget _harness(AuthCubit cubit) {
  return MaterialApp(
    supportedLocales: const [Locale('en'), Locale('ar')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: buildAppTheme(
      brand: AppBrand.parent,
      brightness: Brightness.light,
      locale: const Locale('en'),
    ),
    home: BlocProvider<AuthCubit>.value(value: cubit, child: const AuthPage()),
  );
}

void main() {
  group('AuthCubit.signOut (notes 18, 19)', () {
    late _FakeAuthRepository repository;
    late AuthCubit cubit;

    Future<void> startSignedIn(WidgetTester? tester) async {
      repository = _FakeAuthRepository();
      cubit = AuthCubit(repository);
      cubit.start();
      addTearDown(cubit.close);
      addTearDown(repository.userController.close);
      repository.userController.add(_user());
      // The subscription delivers the user on the next pump/frame.
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state, isA<AuthSignedIn>());
    }

    test('should sign out cleanly when the account stream errors as the '
        'token is revoked (note 18)', () async {
      await startSignedIn(null);
      repository.errorOnSignOut = true;

      await cubit.signOut();

      expect(repository.signOutCalls, 1);
      expect(cubit.state, isA<AuthSignedOut>());
      // No bogus load error: the stream was cancelled before sign-out, so
      // the permission-denied racing it never reaches the cubit.
      expect((cubit.state as AuthSignedOut).message, isNull);
    });

    test('should keep the session live after sign-out, so a later sign-in '
        'in the same page session is still picked up (note 19)', () async {
      await startSignedIn(null);
      await cubit.signOut();
      expect(cubit.state, isA<AuthSignedOut>());

      // A fresh sign-in after the sign-out: the re-subscribed stream must
      // deliver it without any page reload.
      repository.userController.add(_user());
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state, isA<AuthSignedIn>());
    });

    test('should sign out a second time in the same session without a '
        'reload (note 19)', () async {
      await startSignedIn(null);
      await cubit.signOut();
      repository.userController.add(_user());
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state, isA<AuthSignedIn>());

      await cubit.signOut();
      expect(cubit.state, isA<AuthSignedOut>());
      expect((cubit.state as AuthSignedOut).message, isNull);
      expect(repository.signOutCalls, 2);
    });
  });

  group('shouldClearSignInForm (note 18)', () {
    test('should clear after leaving the app in any signed-in state', () {
      for (final previous in <AuthState>[
        AuthSignedIn(_user()),
        AuthPendingApproval(_user()),
        AuthRejected(_user()),
        AuthDisabled(_user()),
      ]) {
        expect(
          shouldClearSignInForm(previous, const AuthSignedOut()),
          isTrue,
          reason: '$previous must empty the form on sign-out',
        );
      }
    });

    test('should keep what was typed after a failed sign-in', () {
      expect(
        shouldClearSignInForm(const AuthLoading(), const AuthSignedOut()),
        isFalse,
      );
    });

    test('should not clear when already signed out or still inside', () {
      expect(
        shouldClearSignInForm(const AuthSignedOut(), const AuthSignedOut()),
        isFalse,
      );
      expect(
        shouldClearSignInForm(const AuthSignedOut(), AuthSignedIn(_user())),
        isFalse,
      );
    });
  });

  group('Sign-in form autofocus (note 28)', () {
    testWidgets('should focus the email field as soon as the form opens', (
      tester,
    ) async {
      final repository = _FakeAuthRepository();
      final testCubit = AuthCubit(repository);
      testCubit.start();
      addTearDown(testCubit.close);
      addTearDown(repository.userController.close);

      await tester.pumpWidget(_harness(testCubit));
      repository.userController.add(null);
      await tester.pump();
      await tester.pump();

      expect(find.text('Welcome back'), findsOneWidget);
      final emailField = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(emailField.focusNode.hasFocus, isTrue);
    });
  });
}
