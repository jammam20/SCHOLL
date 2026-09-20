import 'package:web/web.dart' as web;

/// Web builds: read the key straight out of the Maps `<script>` tag
/// `web/index.html` already loads, rather than duplicating it into Dart
/// source or requiring a second `--dart-define` that the web build does not
/// otherwise need.
String? findMapsApiKey() {
  final scripts = web.document.querySelectorAll('script');
  for (var i = 0; i < scripts.length; i++) {
    final src = (scripts.item(i) as web.HTMLScriptElement?)?.src ?? '';
    if (!src.contains('maps.googleapis.com')) continue;
    final key = Uri.tryParse(src)?.queryParameters['key'];
    if (key != null && key.isNotEmpty) return key;
  }
  return null;
}
