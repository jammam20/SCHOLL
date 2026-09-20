import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:school_shared/school_shared.dart';

import '../../../../app/analytics.dart';
import '../../data/firebase_auth_repository.dart';

sealed class AuthState {
  const AuthState();
}

final class AuthLoading extends AuthState {
  const AuthLoading();
}

final class AuthSignedOut extends AuthState {
  const AuthSignedOut({this.message});

  /// Kept as an [S] rather than a resolved `String`: a Cubit has no
  /// `BuildContext` to localize against, so resolving here would pin every
  /// sign-in failure to English no matter what language the admin picked.
  /// The UI calls `.of(context)` when it renders.
  final S? message;
}

final class AuthSignedIn extends AuthState {
  const AuthSignedIn(this.user);

  final AppUser user;
}

final class AuthPendingApproval extends AuthState {
  const AuthPendingApproval(this.user);

  final AppUser user;
}

final class AuthRejected extends AuthState {
  const AuthRejected(this.user);

  final AppUser user;
}

final class AuthDisabled extends AuthState {
  const AuthDisabled(this.user);

  final AppUser user;
}

// Pure role/status decision logic, extracted so the cross-app role boundary
// (only 'admin'/'staff' may reach AuthSignedIn here — a parent/driver
// account must never see this app's dashboard, even though the same
// `users`/`members` documents back every app) is unit-testable without
// mocking Firebase. Mirrors the equivalent function in the driver and
// parent apps' own auth_cubit.dart — each app enforces its own allowed
// role(s) independently.
AuthState resolveAuthState(AppUser user) {
  // This app serves two roles: full admins, and `staff` — a read-only
  // operational role that gets its own StaffHomePage (see LoginPage,
  // which branches on AuthSignedIn.user.role). Staff are never treated
  // as a subset of admin: they go through the same approval gates below
  // and are handed a shell with no write actions at all, mirroring how
  // firestore.rules spells out every staff grant separately rather than
  // folding it into isSchoolAdmin.
  if (user.role != UserRole.admin && user.role != UserRole.staff) {
    return const AuthSignedOut(
      message: S(
        'This account is not an administrator or school staff account.',
        'الحساب ده مش حساب مدير ولا موظف مدرسة.',
        fr:
            "Ce compte n'est pas un compte d'administrateur ou de personnel "
            'scolaire.',
        es:
            'Esta cuenta no es una cuenta de administrador o de personal '
            'escolar.',
      ),
    );
  }

  // Rejected/pending are checked before the generic isDisabled: every real
  // reject/register write ties isActive to the approved status (isActive is
  // false for both), so isDisabled's `!isActive` alone would always match
  // first and this app would never actually reach the "Registration
  // rejected"/"Waiting for approval" screens below it — isDisabled is only
  // meant to catch a membership that *was* approved and later got
  // suspended/deactivated.
  if (user.isRejected) return AuthRejected(user);
  if (user.isPending) return AuthPendingApproval(user);
  if (user.isDisabled) return AuthDisabled(user);

  if (!user.canAccessApp) {
    return const AuthSignedOut(
      message: S(
        'Your account is not active.',
        'حسابك مش نشط.',
        fr: "Votre compte n'est pas actif.",
        es: 'Su cuenta no está activa.',
      ),
    );
  }

  return AuthSignedIn(user);
}

class AuthCubit extends Cubit<AuthState> with WidgetsBindingObserver {
  AuthCubit(this._repository) : super(const AuthLoading());

  final FirebaseAuthRepository _repository;

  StreamSubscription<AppUser?>? _subscription;

  void start() {
    _subscription ??= _repository.watchUser().listen(
      _handleUser,
      onError: (error, stackTrace) {
        emit(
          const AuthSignedOut(
            message: S(
              'Unable to load your account.',
              'معرفناش نحمّل حسابك.',
              fr: 'Impossible de charger votre compte.',
              es: 'No se pudo cargar su cuenta.',
            ),
          ),
        );
      },
    );
    WidgetsBinding.instance.addObserver(this);
  }

  // Browsers throttle JS timers heavily for background tabs, which can
  // leave an already-open Firestore snapshot listener's callback queued
  // for a long time even though the underlying document changed instantly
  // — e.g. a system admin approved this account from a different tab while
  // this one sat in the background. Re-fetching once the tab regains focus
  // means the app catches up the moment someone actually looks at it again,
  // instead of requiring a manual page reload to "notice" the change.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshNow();
  }

  Future<void> _refreshNow() async {
    try {
      _handleUser(await _repository.fetchCurrentUser());
    } catch (_) {
      // Best-effort nudge — the live subscription above remains the actual
      // source of truth, so a failed refresh here isn't itself an error.
    }
  }

  void _handleUser(AppUser? user) {
    if (user == null) {
      emit(const AuthSignedOut());
      return;
    }

    emit(resolveAuthState(user));
  }

  Future<void> signIn(String email, String password) async {
    emit(const AuthLoading());

    try {
      await _repository.signIn(email, password);
      // Resolve state from a direct fetch rather than waiting on the
      // background subscription to react — see fetchCurrentUser's doc
      // comment for why that stream can't be trusted for this transition.
      _handleUser(await _repository.fetchCurrentUser());
      // Logged only for an actual credential-based sign-in, not the
      // background session-restore path in _handleUser/start().
      if (state is AuthSignedIn) AppAnalytics.logLoginSuccess();
    } catch (_) {
      emit(
        const AuthSignedOut(
          message: S(
            'Email or password is incorrect.',
            'الإيميل أو كلمة السر غلط.',
            fr: "L'e-mail ou le mot de passe est incorrect.",
            es: 'El correo o la contraseña son incorrectos.',
          ),
        ),
      );
    }
  }

  Future<void> register(
    String name,
    String email,
    String password,
    String schoolCode,
  ) async {
    emit(const AuthLoading());

    try {
      // A brand-new registration is always pending — emit that immediately
      // with the user data we already have, instead of waiting on
      // watchUser()'s realtime listener to round-trip back down (see
      // registerAdmin's doc comment).
      final user = await _repository.registerAdmin(
        name: name,
        email: email,
        password: password,
        schoolCode: schoolCode,
      );
      emit(AuthPendingApproval(user));
    } catch (_) {
      emit(
        const AuthSignedOut(
          message: S(
            'We could not create your account.',
            'معرفناش ننشئ حسابك.',
            fr: "Nous n'avons pas pu créer votre compte.",
            es: 'No pudimos crear su cuenta.',
          ),
        ),
      );
    }
  }

  Future<void> signOut() => _repository.signOut();

  @override
  Future<void> close() async {
    WidgetsBinding.instance.removeObserver(this);
    await _subscription?.cancel();
    return super.close();
  }
}
