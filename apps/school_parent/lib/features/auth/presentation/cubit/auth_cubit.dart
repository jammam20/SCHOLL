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
  /// sign-in failure to English no matter what language the parent picked.
  /// The UI calls `.of(context)` when it renders.
  final S? message;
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

final class AuthSignedIn extends AuthState {
  const AuthSignedIn(this.user);

  final AppUser user;
}

// Pure role/status decision logic, extracted so the cross-app role boundary
// (only 'parent' may reach AuthSignedIn here) is unit-testable without
// mocking Firebase. Mirrors the equivalent function in the admin and
// driver apps' own auth_cubit.dart — each app enforces its own allowed
// role(s) independently.
AuthState resolveAuthState(AppUser user) {
  // A signed-in Firebase user with an approved, active school membership in
  // a *different* role (driver/admin/staff) must never reach AuthSignedIn
  // here, or AuthPage would hand them the parent home shell.
  if (user.role != UserRole.parent) {
    return const AuthSignedOut(
      message: S(
        'This account is not a parent account.',
        'الحساب ده مش حساب ولي أمر.',
        fr: "Ce compte n'est pas un compte de parent.",
        es: 'Esta cuenta no es una cuenta de padre o madre.',
      ),
    );
  }

  // See the admin app's resolveAuthState for why order matters here: every
  // real reject/register write ties isActive to the approved status, so the
  // broader isDisabled check must run after isRejected/isPending or it
  // always wins first and those two states become unreachable.
  if (user.isRejected) return AuthRejected(user);
  if (user.isPending) return AuthPendingApproval(user);
  if (user.isDisabled) return AuthDisabled(user);

  if (!user.canAccessApp) {
    return const AuthSignedOut(
      message: S(
        'Your account is not authorized.',
        'حسابك مش مصرّح له.',
        fr: "Votre compte n'est pas autorisé.",
        es: 'Su cuenta no está autorizada.',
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
    _subscribe();
    if (!_observerAdded) {
      WidgetsBinding.instance.addObserver(this);
      _observerAdded = true;
    }
  }

  // The live account subscription, kept separate from start() so sign-out
  // can drop it and re-establish it: see signOut().
  void _subscribe() {
    _subscription ??= _repository.watchCurrentUser().listen(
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
  }

  bool _observerAdded = false;

  // Browsers throttle JS timers heavily for background tabs, which can
  // leave an already-open Firestore snapshot listener's callback queued
  // for a long time even though the underlying document changed instantly
  // — e.g. the school approved something for this account from a different
  // tab while this one sat in the background. Re-fetching once the tab
  // regains focus means the app catches up the moment someone actually
  // looks at it again, instead of requiring a manual page reload to
  // "notice" the change.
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
      await _repository.signIn(email: email, password: password);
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
      // watchCurrentUser()'s realtime listener to round-trip back down
      // (see registerParent's doc comment). That listener is still the
      // live subscription driving this cubit going forward — this is just
      // a fast first paint.
      final user = await _repository.registerParent(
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

  /// Signs out and leaves the session in a clean, still-live state.
  ///
  /// The subscription is cancelled *before* the Firebase sign-out, not
  /// after: the moment the auth token is revoked, the subscription's
  /// Firestore listener on the member document fails with
  /// permission-denied, and that error used to both paint a bogus
  /// "Unable to load your account." on the sign-in form (27 November
  /// test, note 18) and kill the subscription for good — so every later
  /// sign-out in the same page session did nothing visible until a reload
  /// (note 19), because start() never resubscribes a dead subscription.
  /// Cancelling first means no post-sign-out error can ever reach the
  /// cubit; the clean AuthSignedOut below is the only thing the form sees,
  /// and the re-subscribe keeps the session live for the next sign-in.
  Future<void> signOut() async {
    await _subscription?.cancel();
    _subscription = null;
    await _repository.signOut();
    emit(const AuthSignedOut());
    _subscribe();
  }

  @override
  Future<void> close() async {
    WidgetsBinding.instance.removeObserver(this);
    await _subscription?.cancel();
    return super.close();
  }
}
