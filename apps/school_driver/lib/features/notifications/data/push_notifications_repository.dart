import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

/// Registers this device for push notifications once signed in, and keeps
/// the registration fresh across token rotations. Notification *sending* is
/// handled server-side (see functions/src/index.ts: onTripStatusChanged,
/// onDriverLocationWritten) — this is just the client-side registration
/// half, mirrored in every app (school_admin, school_driver, school_parent).
class PushNotificationsRepository {
  PushNotificationsRepository({
    FirebaseMessaging? messaging,
    FirebaseFunctions? functions,
    FirebaseAuth? auth,
  }) : _messaging = messaging ?? FirebaseMessaging.instance,
       _functions = functions ?? FirebaseFunctions.instance,
       _auth = auth ?? FirebaseAuth.instance;

  final FirebaseMessaging _messaging;
  final FirebaseFunctions _functions;
  final FirebaseAuth _auth;

  // `static` on purpose: `register()` is called from a `BlocListener` every
  // time auth state becomes `AuthSignedIn` — the *first* sign-in, but also
  // every sign-in after a sign-out within the same app run, since nothing
  // else gates that call, and each call site does
  // `PushNotificationsRepository().register()` — a brand-new instance every
  // time. An instance field here resets on every call and never actually
  // guards anything; static state survives across instances the way it
  // would on a true singleton, which is what this class conceptually is.
  //
  // Keyed by uid, not a bare bool: a shared driver device (end of shift,
  // next driver signs in without the app being restarted) genuinely does
  // need to re-run this for the new uid — `registerFcmToken` associates the
  // token with whoever is `request.auth.uid` *at call time*, so the second
  // driver's `users/{uid}.fcmTokens` must gain this token too, or they get
  // no push notifications on this device for the rest of the session.
  static String? _registeredForUid;
  // At most one live listener at a time, regardless of how many times
  // `register()` runs: the previous user's `onTokenRefresh` subscription is
  // cancelled before a new one is attached, so a token rotation is never
  // reported once per past sign-in this session — exactly the unbounded
  // pile-up this class used to produce.
  static StreamSubscription<String>? _tokenRefreshSubscription;

  Future<void> register() async {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid == _registeredForUid) return;
    _registeredForUid = uid;

    final settings = await _messaging.requestPermission();
    if (settings.authorizationStatus == AuthorizationStatus.denied) return;

    final token = await _messaging.getToken();
    if (token != null) {
      await _sendToken(token);
    }
    await _tokenRefreshSubscription?.cancel();
    _tokenRefreshSubscription = _messaging.onTokenRefresh.listen(_sendToken);
  }

  Future<void> _sendToken(String token) async {
    try {
      await _functions.httpsCallable('registerFcmToken').call<void>({
        'token': token,
      });
    } catch (_) {
      // Best-effort: a failed registration just means this device won't
      // receive push notifications until the next successful attempt (next
      // sign-in, or the next token refresh).
    }
  }
}
