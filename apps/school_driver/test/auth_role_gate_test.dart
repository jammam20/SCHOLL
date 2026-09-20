import 'package:flutter_test/flutter_test.dart';
import 'package:school_driver/features/auth/presentation/cubit/auth_cubit.dart';
import 'package:school_shared/school_shared.dart';

AppUser _user({
  required UserRole role,
  bool isActive = true,
  bool approved = true,
  MembershipStatus membershipStatus = MembershipStatus.approved,
}) {
  return AppUser(
    uid: 'uid-1',
    schoolId: 'school-1',
    role: role,
    isActive: isActive,
    approved: approved,
    membershipStatus: membershipStatus,
    name: 'Test User',
  );
}

void main() {
  group('resolveAuthState — cross-app role boundary (driver app)', () {
    test('approved driver is signed in', () {
      final state = resolveAuthState(_user(role: UserRole.driver));
      expect(state, isA<AuthSignedIn>());
    });

    test('an approved, active parent account is rejected', () {
      final state = resolveAuthState(_user(role: UserRole.parent));
      expect(state, isA<AuthSignedOut>());
      // Asserts the failure's identity rather than its English wording —
      // the sentence now lives in the presentation layer, in four
      // languages, so a copy tweak shouldn't fail this test.
      expect((state as AuthSignedOut).code, AuthFailureCode.unauthorized);
    });

    test('an approved, active admin account is rejected', () {
      final state = resolveAuthState(_user(role: UserRole.admin));
      expect(state, isA<AuthSignedOut>());
    });

    test('an approved, active staff account is rejected', () {
      final state = resolveAuthState(_user(role: UserRole.staff));
      expect(state, isA<AuthSignedOut>());
    });

    test('a pending driver sees pending-approval, not the trip list', () {
      final state = resolveAuthState(
        _user(
          role: UserRole.driver,
          approved: false,
          membershipStatus: MembershipStatus.pending,
        ),
      );
      expect(state, isA<AuthPendingApproval>());
    });

    test('a suspended driver is disabled, not signed in', () {
      final state = resolveAuthState(
        _user(
          role: UserRole.driver,
          isActive: false,
          membershipStatus: MembershipStatus.suspended,
        ),
      );
      expect(state, isA<AuthDisabled>());
    });

    test('a rejected driver sees the rejected screen, not the trip list', () {
      // isActive: false matches what every real reject write sets — see
      // the admin app's equivalent test for why this fixture must not
      // default to isActive: true.
      final state = resolveAuthState(
        _user(
          role: UserRole.driver,
          isActive: false,
          approved: false,
          membershipStatus: MembershipStatus.rejected,
        ),
      );
      expect(state, isA<AuthRejected>());
    });
  });

  group('authStateForStreamError — sign-out race (driver app)', () {
    test('a stream error while genuinely signed out becomes a plain sign-out, '
        'not a failure', () {
      final state = authStateForStreamError(
        Exception('permission-denied'),
        isSignedIn: false,
      );
      expect(state, isA<AuthSignedOut>());
      // No code at all — the redesigned login screen renders a code as a
      // scary red banner, and there is nothing to explain here: the
      // driver asked to sign out and that is exactly what happened.
      expect((state as AuthSignedOut).code, isNull);
    });

    test('a stream error while still signed in is reported as a failure', () {
      final state = authStateForStreamError(
        Exception('some other error'),
        isSignedIn: true,
      );
      expect(state, isA<AuthSignedOut>());
      expect((state as AuthSignedOut).code, isNotNull);
    });
  });
}
