import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_shared/school_shared.dart';

/// The bug this guards against: nothing in any of these apps ever called
/// `SystemChrome.setSystemUIOverlayStyle`, so the status bar's icon colour
/// was whatever the OS last had — commonly light/white — which is
/// invisible against a light theme's background until something says
/// otherwise. `wrapWithSystemUiStyle`, passed as `MaterialApp.builder`,
/// closes that gap on every screen by deriving the style from the
/// resolved theme instead of leaving it unset.
void main() {
  Widget host(Brightness brightness) => MaterialApp(
    theme: ThemeData(
      brightness: brightness,
      colorScheme: brightness == Brightness.dark
          ? const ColorScheme.dark()
          : const ColorScheme.light(),
    ),
    builder: wrapWithSystemUiStyle,
    home: const Scaffold(body: Text('content')),
  );

  testWidgets('a light theme gets dark status bar icons', (tester) async {
    await tester.pumpWidget(host(Brightness.light));

    final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
    );

    expect(region.value.statusBarIconBrightness, Brightness.dark);
    expect(region.value.systemNavigationBarIconBrightness, Brightness.dark);
  });

  testWidgets('a dark theme gets light status bar icons', (tester) async {
    await tester.pumpWidget(host(Brightness.dark));

    final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
    );

    expect(region.value.statusBarIconBrightness, Brightness.light);
    expect(region.value.systemNavigationBarIconBrightness, Brightness.light);
  });

  testWidgets('the wrapped content still renders', (tester) async {
    await tester.pumpWidget(host(Brightness.light));
    expect(find.text('content'), findsOneWidget);
  });

  testWidgets('a null child (MaterialApp.builder\'s own contract) does not throw', (
    tester,
  ) async {
    late Widget Function(BuildContext, Widget?) builder;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) {
          builder = wrapWithSystemUiStyle;
          return builder(context, null);
        },
        home: const SizedBox.shrink(),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
