# CURRENT_STATE.md

Baseline audit of this repository. Every statement below was verified against the working
tree, git history, Firebase configuration, or a command actually run on this machine.
Where something could not be verified, it is marked **UNVERIFIED** rather than assumed.

- **Audit date:** 2026-09-18
- **Branch:** `main`, working tree clean, up to date with `origin/main` (`https://github.com/jammam20/SCHOLL.git`)
- **HEAD:** `99a54e3` — *feat(driver): guard trip completion, and add "Drop off all"* (2026-09-14)

---

## 1. Stack and shape (verified)

Dart/Flutter workspace (`workspace:` in root `pubspec.yaml`), five packages, one root
`pubspec.lock`. No `melos.yaml`; Melos scripts live under the `melos:` key.

| Package | Dart files in `lib/` | Feature dirs |
|---|---|---|
| `apps/school_admin` | 87 | 29 |
| `apps/school_parent` | 59 | 13 |
| `apps/school_driver` | 45 | 14 |
| `apps/school_super_admin` | 17 | 6 |
| `packages/school_shared` | — | 23 models, 19 enums, 2 domain engines, 3 utils, 10 shared UI components |

State management is `flutter_bloc` (Cubits + Blocs). `go_router` is declared in the root
and app pubspecs but has **zero import sites** across `apps/` and `packages/` — navigation
is plain `Navigator`. Android + Web platform folders exist for all four apps; **no iOS
folder** in any app.

---

## 2. Features currently implemented

### Parent (`apps/school_parent`)
- **Auth** — Firebase Auth with a parent-role gate (`features/auth`).
- **Home / child day dashboard** — multi-child switcher, per-child journey card, journey
  timeline and stage visuals (`features/home`).
- **Live tracking** — RTDB-backed bus position (`parent_tracking_repository.dart`),
  Google Map with animated marker, ETA computation (`domain/parent_trip_eta.dart` on top of
  `school_shared/domain/eta_engine.dart`), route deviation display.
- **Trips** — active-trip selection (`domain/pick_active_trip.dart`), journey stages, stop order.
- **Students** — child settings, child pickup-location picker, audit log access.
- **Messages** — contact-school page, parent request threads.
- **Notifications** — in-app inbox, FCM push registration, per-type visuals/text,
  notification routing, notification preference settings.
- **Community** — posts, composer, detail, reactions/comments, report dialog.
- **Profile, onboarding, legal, analytics, language sync.**

### Driver (`apps/school_driver`)
- **Auth** — driver-role gate with typed auth-failure messages.
- **Trip lifecycle** — `TripsBloc`, trip detail page, status transitions via
  `trips_repository.updateStatus`, guarded by `TripStatus.canTransitionTo`.
- **Trip completion guard** — `domain/trip_completion_guard.dart`: blocks completion on
  unaccounted students, students still on board, not-at-school (300 m radius), unknown
  school location, or unknown GPS position.
- **Stop order / boarding** — `stop_order_view.dart`, `domain/stop_progress.dart`,
  "Drop off all" bulk action, absence reporting at a stop.
- **Live GPS** — `tracking/data/driver_tracking_repository.dart` writing to RTDB, tracking
  status model and on-screen banner, `trip_location_repository.dart`.
- **Emergencies** — creation/resolution gated by `school_shared/utils/emergency_rules.dart`.
- **Incidents** — report dialog + repository.
- **Inspections** — checklist domain + page.
- **Pickup verification** — repository + sheet.
- **Audit log, profile, onboarding, legal, notifications (FCM), language sync.**

### Admin (`apps/school_admin`)
27 data repositories across 29 feature dirs. Verified surfaces:
- **People** — students, parents (+ detail), drivers, driver management/profiles/performance, staff home.
- **Fleet** — buses, vehicles (+ detail, management page), maintenance.
- **Operations** — live ops tab (RTDB tracking, `domain/trip_path.dart`), trips, trip
  reassignment dialog, route deviations, pickup points (+ `domain/nearest_pickup_point.dart`),
  routes.
- **Control center dashboard**, **reports tab**, **analytics tab** incl. safety analytics
  and pickup-verification analytics.
- **Incidents**, **emergencies**, **audit trail page**.
- **Messaging** — parent messages list + admin thread page.
- **Community moderation** — admin community page, post detail, report handling.
- **Global search**, **school directory**, **location picker**, **map geocoding service**
  (web/stub conditional import), **profile**, **onboarding**, **legal**.

### Super Admin (`apps/school_super_admin`) — for completeness
`super_admin_repository.dart` implements exactly: `createSchool`, `setSchoolActive`,
`approveAdmin`, `rejectAdmin`. Plus auth, profile, onboarding, legal, audit log.

### Shared (`packages/school_shared`)
Design tokens, locale-aware typography, `buildAppTheme` with four `AppBrand` seeds, 10
shared components, `eta_engine`, `deviation_engine`, `emergency_rules`, `geo`, `dates`,
and the `S(en, ar, {fr, es})` i18n type in `design/app_settings.dart`.

---

## 3. Partial or incomplete

- **Firebase Storage is configured but unused.** `firebase_storage` is a declared
  dependency, and `firebase/storage.rules` defines a `schools/{schoolId}/profilePhotos/{uid}`
  path — but no file under any app's `lib/` imports `firebase_storage`. The rules file says
  so itself in a comment: no feature uploads a file yet. No upload UI exists.
- **`go_router` declared, never used** (0 import sites) — dead dependency in 5 pubspecs.
- **`school_super_admin` has no `test/` directory** — zero test coverage.
- **`packages/school_shared` has no `analysis_options.yaml`**; all four apps do.
- **Three Cloud Functions are `RETIRED` but still in source and still exported**:
  `updateTripStatus` (index.ts:88), `setTripStopOrder` (:167), `updateSchoolLocation` (:239).
  Each carries a comment saying it is superseded by a direct Firestore write.
- **`backfillSchoolAuthorization`** (index.ts:1640) is a one-time migration callable that
  remains in the deployable surface.
- **Android release builds sign with the debug keystore** in all four apps
  (`signingConfig = signingConfigs.getByName("debug")`, with an explicit `// TODO: Add your
  own signing config for the release build.` — the only TODOs in the repo, alongside the
  unchanged `applicationId` TODO).

---

## 4. Known bugs and technical debt (verified)

### Environment — resolved 2026-09-18

The toolchain mismatch found in the original audit is fixed. `C:\src\flutter` — the only
Flutter SDK on this machine and the one already on `PATH` — was moved from tag `3.35.3` to
tag **`3.47.0`** (commit `4cf24164269`, 2026-08-11), which is what `.dart_tool/version` and
the README call for. Nothing in the repository was changed to achieve it: no pubspec
constraint, no dependency, no source file, no Firebase configuration.

- **Active toolchain:** Flutter **3.47.0** • Dart **3.13.0** • engine `5f77625673` •
  DevTools 2.60.0 • channel `[user-branch]` (the expected result of pinning an exact
  release by tag checkout, not a fault).
- **Dependency resolution succeeds.** `flutter pub get` rewrote
  `.dart_tool/package_config.json` in place; its 198 entries now resolve to `C:/src/flutter`
  and this machine's pub cache instead of the previous machine's
  `C:/Users/Administrator/...` paths. `pubspec.lock` is unchanged and no generated state
  had to be deleted.
- **`.claude/launch.json`** (gitignored, untracked) had its four dev-server paths repointed
  from the previous machine's checkout to `C:/Users/compumarts/school`.

### Android — verified working 2026-09-18

Android builds and emulator execution were brought up on this machine. Nothing in the
repository was changed to achieve it; both fixes below live entirely in the local
environment and the Android SDK.

- **Emulator:** the pre-existing AVD `Medium_Phone_API_35` (android-35
  `google_apis_playstore`, x86_64, 2 GB RAM) starts and runs as `emulator-5554` —
  Android 15, API 35. `flutter devices` lists it alongside Windows, Chrome and Edge.
- **Acceleration:** `emulator -accel-check` reports **AEHD 2.2 installed and usable**.
  Virtualization is not a blocker on this machine.
- **API 37 platform:** available locally through the SDK alias described below, satisfying
  the apps' `compileSdk = maxOf(flutter.compileSdkVersion, 37)` (Flutter 3.47's own default
  is 36).
- **Build:** `flutter build apk --debug` for `apps/school_driver` succeeded in 471 s,
  producing `app-debug.apk` (176 MB).
- **Install and launch:** installed with `adb install -r` (`Success`) and launched to
  `ResumedActivity: com.jammam.schoolbus.driver/.MainActivity`. The app rendered the
  onboarding flow and reached the login screen, with no app errors in logcat.

**Environment workaround 1 — redirect `TEMP`/`TMP` for any Android build.** Android builds
must run with `TEMP` and `TMP` set to `C:\Users\compumarts\.gradle\tmp`. Java's NIO
`Selector.open()` creates an internal AF_UNIX socket pair, and AF_UNIX socket creation fails
anywhere under `%LOCALAPPDATA%\Temp` on this machine while working in other directories.
Without the redirect every Gradle invocation dies at
`java.io.IOException: Unable to establish loopback connection`
(`PipeImpl` → `UnixDomainSockets.connect0` → `SocketException: Invalid argument`) before any
project code is compiled. Ruled out as causes: TCP loopback (works on IPv4 and IPv6), the
`hosts` file, the JDK (Adoptium 25 fails identically to the bundled JBR 17), the `afunix`
driver (running), the Winsock catalog (all Microsoft providers), Defender Controlled Folder
Access (disabled) and 8.3 short paths.

**Environment workaround 2 — local `platforms/android-37` SDK alias.** Google no longer
publishes a bare `platforms;android-37`; API 37 ships only as `android-37.0`, `37.1` and
`37.2`. The project's pinned AGP 9.1.0 asks the SDK for the legacy hash `android-37` and
fails with `Failed to find target with hash string 'android-37'`. `platforms;android-37.0`
is installed, and `platforms/android-37` is a local copy of it whose `source.properties`
declares `AndroidVersion.ApiLevel=37` instead of `37.0` — the same base platform
(`IsBaseSdk=true`, `ro.build.version.sdk=37`), relabelled to what AGP 9.1.0 expects.
Deleting that directory reverses it. The alternative is raising the project's AGP version,
which is a repository change and was deliberately not made.

### Repository debt

- **No `CLAUDE.md` anywhere** in the repo or in `~/.claude/`. Project conventions live only
  in `README.md` and `design-system/MASTER.md`.
- **Four boilerplate app READMEs** (`apps/*/README.md`) are untouched `flutter create`
  output and carry no project information.
- **Stale local artifacts**, gitignored and untracked: `_backup_phase2/` (contains
  `admin_home_page.dart.bak`), `functions/apps/school_admin/lib/features/...` (an empty
  directory tree mirroring the admin app inside `functions/`).
- **Zero `TODO`/`FIXME`/`HACK` markers** in any `.dart` or `.ts` source — the only TODOs
  are the two `flutter create` defaults per app in `build.gradle.kts`.
- **Two conflicting design-system documents.** `design-system/MASTER.md` (light Flutter
  token system, per-app accent seeds) and `design-system/jammam-school-bus/MASTER.md`
  (dark web/CSS palette, `#0F172A` background). The root file states it takes precedence;
  `design-system/pages/` and `design-system/jammam-school-bus/pages/` are both empty.
- **`design-system/MASTER.md` references a "Final Report"** listing which screens were
  RTL-verified. No such file exists in the repository, so per-screen RTL coverage is
  **UNVERIFIED**.

---

## 5. Firebase / Maps / FCM / Storage status

**Project:** `sharlok-ef2b4` (`.firebaserc`).

- **Firestore** — `firebase/firestore.rules` (974 lines), `firestore.indexes.json`
  (11 composite indexes).
- **Realtime Database** — `firebase/database.rules.json` (85 lines). Used by driver
  (write), parent and admin (read) for live bus location at
  `schools/$schoolId/trips/$tripId/location`.
- **Cloud Functions** — `functions/src/index.ts` (~1700 lines) + `notification_messages.ts`.
  17 exported symbols: 13 live, 3 `RETIRED`, 1 one-time migration. Live triggers cover
  membership sync, trip status, driver absence, boarding changes, trip assignment, stop-order
  routing, school messages, driver location, parent messages, three community events, and
  `registerFcmToken`. Node 22, firebase-admin ^13, firebase-functions ^6.
- **Hosting** — four targets in `firebase.json` (`admin`, `driver`, `parent`, `super-admin`)
  mapped in `.firebaserc` to sites `sharlok-ef2b4`, `school-driver-demo`,
  `school-parent-demo`, `school-super-admin-f260f`. Deploy status of any target is
  **UNVERIFIED** (not checkable from the repo).
- **Emulators** — configured on non-default ports: firestore 8180, database 9100, auth 9199,
  UI disabled.
- **FCM** — implemented in parent, driver, and admin (`push_notifications_repository.dart`
  + `app/app.dart` + `main.dart` in each), server side by `registerFcmToken` and the
  document triggers. `school_super_admin` has no FCM integration.
- **Crashlytics** — initialized in all four apps' `main.dart`. **Analytics** — parent,
  driver, admin only (`app/analytics.dart`). **Storage** — see §3, unused.
- **Maps** — Google Maps in parent, driver, admin (`google_maps_flutter`, `geolocator`).
  `school_super_admin` uses neither. Server-side road routing calls the Directions API from
  `functions/src/index.ts`.
- **Firebase client config is NOT in git.** `apps/*/lib/firebase_options.dart` and
  `apps/*/android/app/google-services.json` are gitignored (`.gitignore:84,86`) and
  untracked since `636081f`. They exist locally. `school_super_admin` has no
  `google-services.json` and no `apps/school_super_admin/firebase.json`, matching its
  Dart-only Firebase initialization.

---

## 6. Security and Firestore-rule status

**Rules coverage** — `firebase/firestore.rules` defines 16 helper functions and ~45 match
blocks. Authorization helpers: `isSystemAdmin`, `isActiveMember`, `isSchoolAdmin`,
`isSchoolStaff`, `isSchoolDriver`, `isSchoolParent`, `isSelf`, `isSelfServeRole`. Business
invariants enforced in rules, not just client code: `isValidTripTransition`,
`isWithinTripStartWindow`, `isBeforeAbsenceCutoff`, `schoolHasLocation`, `busCapacityFor`,
`boardedOnboardCount`. `systemAdmins/{uid}` is write-closed unconditionally (the first
super admin must be seeded out of band).

**RTDB rules** — default deny at root. Live-location read/write requires the caller's uid to
appear under `authorizedSchools/$uid/$schoolId`, a node mirrored from Firestore by the
`syncSchoolMembership` function and writable only by the Admin SDK. Writes additionally
require `driverId === auth.uid` on both existing and new data, with per-field range
validation on latitude/longitude and `$other: false`.

**Storage rules** — default deny; one reserved profile-photo path with 5 MB + `image/*`
constraints, gated by the same Firestore membership documents.

### Findings

1. **A Google Maps / Directions API key is committed to this repository, in four tracked
   files** — contradicting `README.md`, which states the key "is **not committed** anywhere
   in this repo" and lists it under "Never commit":
   - `functions/src/index.ts:855` (`DIRECTIONS_API_KEY`), committed in `e3abd0f`
   - `apps/school_parent/web/index.html:41`, `apps/school_driver/web/index.html:41`,
     `apps/school_admin/web/index.html:42` — the same key, committed in `799724d`

   All four are tracked and pushed to a GitHub remote. The key value is deliberately not
   reproduced here. Remediation (rotation, restriction, history rewrite) has **not** been
   started anywhere in the repo.
2. **Android release signing uses the debug keystore** in all four apps (see §3).
3. No Admin SDK service-account JSON, keystore, or `key.properties` is tracked — verified
   by `git ls-files`.

---

## 7. Test and analyzer status

Everything below was executed on 2026-09-18 under Flutter 3.47.0 / Dart 3.13.0.

**Analyzer: `flutter analyze` over the whole workspace → `No issues found!` (34.8 s).**
The README's "kept at zero analyzer issues" claim is confirmed.

**Dart tests: 301 passed, 0 failed.**

| Package | Test files | Tests executed | Result |
|---|---|---|---|
| `apps/school_driver` | 8 | 105 | All tests passed |
| `apps/school_parent` | 7 | 79 | All tests passed |
| `packages/school_shared` | 9 | 78 | All tests passed |
| `apps/school_admin` | 7 | 39 | All tests passed |
| `apps/school_super_admin` | 0 | 0 | no `test/` directory |

Executed counts exceed the raw `test(`/`testWidgets(` call-site counts in the driver and
parent suites because several of their cases are generated in loops.

**Firestore/RTDB rules tests: still UNVERIFIED.** `firebase/tests/`
(`@firebase/rules-unit-testing`, run with `node --test test/*.test.js`) covers
`tenant_isolation`, `rtdb_isolation`, `bus_capacity`, `boarding_race`,
`trip_lock_concurrency`, `audit_trail`. Not executed — it needs the Java-based Firebase
Emulator Suite, which is outside the Flutter toolchain.

**i18n completeness: verified by the repository's own checker.**
`dart tool/check_translations.dart` now runs and exits 0 — **1736/1736 sites complete**
(`school_shared` 6/6, admin 874/874, parent 506/506, driver 255/255, super-admin 95/95).

**Runtime check.** `apps/school_driver` was served on the web target
(`flutter run -d web-server --web-port 8767`). It compiled, initialized all eight Firebase
modules (core, firestore, functions, analytics, auth, database, messaging, storage),
rendered the onboarding flow, and reached an interactive login screen with no runtime
errors. The parent, admin and super-admin apps were not launched, though all four analyze
clean.

---

## 8. Most recent work and where the project stopped

Development is continuous through **2026-09-14**; there are no commits after that date, and
nothing is staged or uncommitted.

The last four working days:

| Date | Commit | Work |
|---|---|---|
| 09-12 | `2e58c88` | Production hardening — GPS failure handling, bus capacity enforcement, audit trail, concurrency safety |
| 09-13 | `68000c2`, `19fb8dc`, `1a7e6f7` | 4-language i18n (ar/en/fr/es): foundation + language picker + localized notifications, then driver/super-admin, then admin/parent |
| 09-14 | `3afeb21` | Absence reporting reaches the parent — driver repo, parent journey card, notification text/visuals, new `AttendanceRecord` model, and a new `onDriverAbsenceReported` function |
| 09-14 | `99a54e3` | **HEAD** — driver trip-completion guard (new `trip_completion_guard.dart` + 159 lines of tests) and a "Drop off all" bulk action |

**Stopping point:** the final commit is additive only (+561 lines, 0 deletions) across four
driver-app files and touches nothing else. The project stopped mid-stream on the **driver
trip lifecycle**, immediately after i18n was completed across all four apps. No in-progress
branch, stash, or uncommitted work exists to resume from.

---

## 9. Documentation vs. code discrepancies

| # | `README.md` says | Repository actually shows |
|---|---|---|
| 1 | The Maps API key "is **not committed** anywhere in this repo"; never commit a real key in `web/index.html` | A real key is committed in three `web/index.html` files and in `functions/src/index.ts:855` (§6) |
| 2 | §4: the repo "already contains everything needed" — `firebase_options.dart` and `google-services.json` are "safe to commit (and required, for the project to build at all)" | Both are gitignored and untracked since `636081f`. A fresh clone will not build without them |
| 3 | §9: "Only `packages/school_shared` and `apps/school_driver` currently have automated tests"; admin, parent and super-admin have "no test coverage yet" | `apps/school_admin` has 7 test files / 39 cases and `apps/school_parent` has 7 files / 52 cases. Only `school_super_admin` has none |
| 4 | §9 lists only Dart tests | `firebase/tests/` holds six emulator-based rules/concurrency test suites, undocumented in the README |
| 5 | §7: deploy four functions (`syncSchoolMembership`, `onTripStatusChanged`, `onDriverLocationWritten`, `registerFcmToken`) | 13 live functions exist, including `onDriverAbsenceReported`, `onTripBoardingChanged`, `onTripAssignmentChanged`, `onTripStopOrderRouted`, `onSchoolMessageCreated`, `onParentMessageCreated`, and three community triggers |
| 6 | Prerequisites: Flutter 3.47.0 / Dart 3.13.0 | **No longer a discrepancy as of 2026-09-18** — installed and verified: Flutter 3.47.0 / Dart 3.13.0, satisfying the workspace's `^3.13.0` constraint. The Android build/emulator limitation recorded in §4 is independent of the SDK version and still applies |
| 7 | No mention of Firebase Hosting | Four hosting targets are configured in `firebase.json` and mapped to four sites in `.firebaserc` |
| 8 | No mention of emulator ports | `firebase.json` overrides them (firestore 8180, database 9100, auth 9199, UI off) |
| 9 | `design-system/MASTER.md` cites a "Final Report" of RTL-verified screens | No such file exists in the repository |
| 10 | `design-system/MASTER.md` says `go_router` is "a declared but unused dependency" | Confirmed accurate — 0 import sites |

---

## 10. Driver-app UI/UX overhaul (2026-09-19, uncommitted)

A full redesign of `apps/school_driver` was carried out on top of the baseline above. It is
**presentation-only**: no repository, bloc, Firestore/RTDB schema, rule, guard or state-machine
behaviour was changed, apart from the two counting bugs listed below. All 156 driver tests,
95 shared tests, 39 admin tests and 79 parent tests pass; `flutter analyze apps packages` is
clean; `dart tool/check_translations.dart` reports 1808/1808 across ar/en/fr/es.

### New layer: `apps/school_driver/lib/design/`

`driver_tokens.dart` (tap-target floors — 56dp routine, 72dp primary; motion durations that
collapse under `MediaQuery.disableAnimations`; `DriverUrgency`; `driverForegroundOn`) plus
`DriverSurface`/`DriverPanel`/`DriverIconTile`, `DriverPrimaryAction`/`DriverSecondaryAction`,
`DriverStatusPill`, `DriverMetric`, `DriverProgressTrack`, `DriverAlertBanner`,
`DriverSection`, `DriverActionBar` and `DriverChoiceRow`. Everything resolves to the shared
`AppColorTokens`/`AppSpacing`/`AppRadius`, so the four apps remain one family.

### Defects found by running the app, not by reading it

| # | Defect | Cause | Fix |
|---|---|---|---|
| 1 | The live-trip card rendered as a correctly sized, completely **empty** card | `BoxDecoration` refuses to paint a non-uniform border together with a `borderRadius`; the throw inside `RenderDecoratedBox.paint` aborted the decoration *and* the children | Uniform border; the accent edge became a positioned child (`driver_surface.dart`) |
| 2 | The count "1 / 8" rendered as "/ 8 1" in Arabic | Two separate `Directionality(ltr)` islands inside an RTL row are still laid out right-to-left | One `Directionality` around the whole count (`driver_metric.dart`) |
| 3 | The SOS button covered "Drop off all" at most scroll positions | A floating button is pinned to the viewport while content scrolls underneath | SOS docked into `DriverActionBar`'s new `leading` slot; compact square form |
| 4 | The map's "fit route" control sat on Google's attribution in RTL | `PositionedDirectional(bottom, end)` resolves to bottom-left in Arabic | Both map controls stacked at the top-end corner, restyled to 48dp |
| 5 | Every filled control was illegible in dark mode | `Colors.white` hardcoded on tones that are deliberately *light* in the dark palette (white on `0xFF5FBF8A` is ~2.2:1) | `driverForegroundOn` picks the higher-contrast of near-black/white; WCAG AA held by test |
| 6 | Screen readers announced button labels twice | A `Semantics(label:)` wrapper merging with the child `Text`'s own label | `excludeSemantics: true` on the three wrappers that set a label |
| 7 | **"N stops left" counted the school** — an eight-child run with one aboard still read 8 | `computeTripEta` counted every `TripStopPoint`, including the `isSchool` sentinel | `stopsCompleted`/`stopsRemaining`/`routeProgressFraction` now exclude school stops (`eta_engine.dart`). Also corrects the admin console's "X of Y stops done" |
| 8 | The home card's "remaining" ignored boarding on outbound trips | Counted `total - droppedOff` in both directions | Per-leg: `total - boarded` outbound, `total - droppedOff` on return (`_TripEntry.remaining`) |

Defects 7 and 8 were reported by the project owner during the redesign; the rest were found
by running the app on the Android emulator.

### New regression tests

`driver_surface_test.dart` (4), `driver_metric_test.dart` (3), `driver_controls_test.dart` (8),
`driver_contrast_test.dart` (12), plus four new cases in `eta_engine_test.dart`. Tests 1, 2 and
6 were each confirmed to fail against the unfixed code before the fix was restored.

### Verified on the Android emulator (`emulator-5554`, real ADB GPS)

Home list, live-trip card, trip workspace, stop timeline with board/drop-off rows, docked
action bar, profile, dark mode, and a road-following route polyline between the bus and the
next stop (confirmed by moving the test GPS to Nasr City and observing the line follow streets
rather than cutting straight). **Not** device-verified: the sign-in and onboarding screens,
which would require signing the test driver out, and the pre-trip inspection screen, which is
unreachable while the test trip is already active.

### Still counted with the school included

`ParentTripEtaResult.stopNumber` / `.totalStops` — the parent app's "Stop X of Y on today's
route" — are derived from the full `stopOrder` and still include the school. Left unchanged
because the instruction was scoped to the driver's count.

---

## 11. Final real-device driver audit (2026-09-19, uncommitted)

A full walkthrough of the redesigned `apps/school_driver` on the Android emulator with real
ADB GPS, covering login/logout/session persistence, two complete trips (one continuing the
existing boarded/absent/dropped-off trip through to completion, one run start-to-finish
including pre-trip inspection and `Start trip`), the post-trip inspection's pass/fail paths,
and Arabic/English/dark/light. Three more real bugs were found this way and fixed; none were
found by re-reading the code.

### Bugs found and fixed

| # | Defect | Root cause | Fix |
|---|---|---|---|
| 1 | Signing out showed a scary red "Couldn't sign you in" banner, every time | `watchUser()`'s Firestore listener can receive a `permission-denied` stream error from the same sign-out that just revoked its token, arriving before `authStateChanges()`'s `null` event finishes propagating — a race, not a real failure. `AuthCubit`'s `onError` treated every stream error as a credential failure | New pure function `authStateForStreamError(error, {isSignedIn})` in `auth_cubit.dart`: only reports a code when the device is still actually signed in. `FirebaseAuthRepository.isSignedIn` added as the synchronous check. Confirmed live: sign-out while a session is actively subscribed (the exact race) is now clean |
| 2 | A driver who correctly reported a student "not at stop" could **never complete the trip** — the confirm dialog's own text says this should be enough | `_passesCompletionGuard` in `trip_detail_page.dart` built its `excusedStudents` set from `student.isAbsentToday` only (the official parent/school flag). The driver's own report lands in `attendanceRecords`, which firestore.rules lets a driver *write* but never *read back* — so the guard had no way to know about it | `StopOrderView` gained an `onAbsenceReported` callback, fired alongside its existing local `_absenceReported` set; `_TripDetailPageState` collects it into `_driverReportedAbsentIds` and `_TripActions` now unions that into `excusedStudents`. Confirmed live: reported the same test student twice (once before, once after the fix) — blocked before, completed after |
| 3 | The status bar's clock/signal/battery icons could render invisibly (light icons on a light screen) until Flutter's first frame painted, and nothing kept them correct after that either | No app anywhere in the repo ever called `SystemChrome.setSystemUIOverlayStyle`; native `styles.xml` never set `android:windowLightStatusBar` for the light theme either | New shared `wrapWithSystemUiStyle` in `packages/school_shared` (`MaterialApp.builder`), wired into driver **and parent** (identical bug, flagged by the project owner for both); `android:windowLightStatusBar=true` added to both apps' light-theme `styles.xml` (not the `-v31` branded splash, which already has enough contrast for white icons). The driver home tab's `Scaffold.body` also gained a `SafeArea(bottom: false, …)` — it has no `AppBar`, so nothing was previously establishing its top inset |

### Verified for real this pass, not just read

Sign-out/sign-in with the actual driver1 credentials · invalid-credential error text · session
persistence across a real process kill in both the signed-in and signed-out state · language
switch (ar/en/fr/es) and dark/light on the login screen itself · **boarding's 100 m safety
radius accepting at the real registered pickup point and rejecting away from it** (not from
code inspection — moved the emulator's GPS to each of 8 real Cairo coordinates pulled live
from the admin console) · the driver-report-not-at-stop flow end to end, including the
confirm dialog's exact wording · bulk drop-off ("N of 8 picked up") reporting an
**intermediate** count mid-batch before settling on the true final count, which is correct
sequential-transaction behaviour, not the bug it first looked like · trip completion blocked
correctly, then unblocked correctly, after the fix · post-trip inspection's critical-failure
block dialog · a full second trip run through `Start trip → pre-trip inspection (all-pass) →
starting (nearest-neighbour pickup order computed from a live GPS fix) → active`.

### Deliberately not fixed

The admin console's own Trips list occasionally renders one card's route/bus name as blank
placeholders even after a reload, for a trip the driver app renders correctly from the same
document — an admin-side display bug, out of this audit's driver-only scope.

## 12. Cross-app safe-area sweep (2026-09-20, uncommitted)

Section 11's safe-area work covered `school_driver` only. The user pushed back that many
pages still sat under the system bars, and they were right: the other three apps had
**zero** uses of `MediaQuery.viewPadding`/`viewInsets` anywhere in `lib/`, so nothing in
them cleared the gesture-navigation bar at the bottom.

### What was actually wrong, and what was not

The **top** inset was never the problem. Every tab page in all four apps returns a
`Scaffold` with an `AppBar`, and an `AppBar` consumes the status-bar inset itself, so the
tab-shell `Scaffold`s that hold an `IndexedStack` without a `SafeArea` are correct as
written. Likewise, a tab page nested inside a shell whose `Scaffold` has a
`bottomNavigationBar` inherits a `MediaQuery` whose bottom padding that bar has already
consumed, so those pages needed nothing either.

The real gap was **pushed, full-screen pages**: a `Scaffold` with an `appBar` but no
`bottomNavigationBar` of its own, whose body is a scrollable. Those ended flush against
the gesture bar, burying the last row of every list and every bottom-anchored composer.

| App | Pushed pages fixed |
| --- | --- |
| `school_parent` | 7 |
| `school_admin` | 9 |
| `school_super_admin` | 1 |
| `school_driver` | 0 (already done in §11) |

### How each class was fixed

* **15 scrollable pages** — body wrapped in `SafeArea(top: false, …)`. `SafeArea` reads
  `MediaQuery.padding`, which collapses to zero while a keyboard is open, so on the pages
  with a message composer (`parent_thread_page`, `admin_thread_page`, `contact_school_page`)
  it does *not* stack a dead strip above the keyboard the way a raw `viewPadding` read
  would. That is why `SafeArea` was chosen over padding arithmetic here.
* **2 full-bleed map pickers** (`child_location_picker_page`, admin `location_picker_page`)
  — a `SafeArea` would have left a strip of scaffold colour under the map, so instead the
  bottom inset was added to the two bottom-anchored overlays' `PositionedDirectional`
  offsets. The "tap the map to pick a location" confirmation card was pinned at
  `bottom: AppSpacing.lg`, i.e. genuinely underneath the gesture bar on a real device.
* **1 modal sheet** (`pickup_verification_sheet`) — `showModalBottomSheet` lays its content
  out over the gesture bar, and this sheet only compensated for `viewInsets` (the keyboard).
  It now adds `MediaQuery.paddingOf(sheetContext).bottom` as well.

### Status

`flutter analyze` across all four apps and `school_shared`: **No issues found.**
`flutter test`: **375 passing.** `dart tool/check_translations.dart`: **1809/1809.**
Not yet verified on a real device — this pass is static and test-verified only.
