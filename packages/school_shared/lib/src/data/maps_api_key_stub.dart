/// Non-web builds: the key comes from a compile-time define, supplied from
/// the same `android/local.properties` `MAPS_API_KEY` line the Android
/// build already reads for the native Maps SDK (see README) — so the real
/// key still never enters git or Dart source:
///
/// ```
/// flutter run --dart-define=MAPS_API_KEY=<the same key>
/// ```
///
/// Returns null when the define is absent, which callers turn into an
/// explicit "search isn't available in this build" message rather than a
/// silent empty result list.
String? findMapsApiKey() {
  const key = String.fromEnvironment('MAPS_API_KEY');
  return key.isEmpty ? null : key;
}
