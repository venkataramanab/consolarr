// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

late NavigatorState _navigator;

Widget _app({bool reduceMotion = false, bool systemReduce = false}) =>
    MaterialApp(
      theme: ConsolarrTheme.dark(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: systemReduce),
        child: ConsolarrEffectsScope(reduceMotion: reduceMotion, child: child!),
      ),
      home: Builder(
        builder: (context) {
          _navigator = Navigator.of(context);
          return const Scaffold(body: Text('Below'));
        },
      ),
    );

Future<void> _push(WidgetTester tester) async {
  _navigator.push<void>(
    MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Center(child: Text('Above'))),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 80));
}

double _opacityOfAbove(WidgetTester tester) {
  final fades = find.ancestor(
    of: find.text('Above'),
    matching: find.byType(FadeTransition),
  );
  return tester
      .widgetList<FadeTransition>(fades)
      .map((f) => f.opacity.value)
      .reduce((a, b) => a * b);
}

void main() {
  testWidgets('the Android transition is the explicit Consolarr builder', (
    tester,
  ) async {
    await tester.pumpWidget(_app());
    final theme = Theme.of(tester.element(find.text('Below')));
    expect(
      theme.pageTransitionsTheme.builders[TargetPlatform.android],
      isA<ConsolarrPageTransitionsBuilder>(),
    );
  });

  testWidgets('with motion allowed the pushed page moves in', (tester) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    await _push(tester);
    final moved = tester.getTopLeft(find.text('Above')).dx;
    // Mid-transition the page is off its resting place.
    await tester.pumpAndSettle();
    final rest = tester.getTopLeft(find.text('Above')).dx;
    expect(moved, isNot(rest));
  });

  for (final (name, app) in <(String, Widget)>[
    ('the app setting', _app(reduceMotion: true)),
    ('the system setting', _app(systemReduce: true)),
  ]) {
    testWidgets('with $name on, the page cross-fades and never moves', (
      tester,
    ) async {
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      await _push(tester);
      final midTransition = tester.getTopLeft(find.text('Above')).dx;
      final opacity = _opacityOfAbove(tester);
      expect(opacity, inInclusiveRange(0.01, 0.99));
      // The page below stays where it was throughout.
      expect(tester.getTopLeft(find.text('Below')).dx, 0);
      for (final t in [SlideTransition, ScaleTransition]) {
        expect(
          find.ancestor(of: find.text('Above'), matching: find.byType(t)),
          findsNothing,
          reason: '$t',
        );
      }
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('Above')).dx, midTransition);
      expect(_opacityOfAbove(tester), 1);
    });

    testWidgets('with $name on, going back cross-fades too', (tester) async {
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      await _push(tester);
      await tester.pumpAndSettle();
      final rest = tester.getTopLeft(find.text('Above')).dx;
      _navigator.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.getTopLeft(find.text('Above')).dx, rest);
      expect(_opacityOfAbove(tester), inInclusiveRange(0.01, 0.99));
      await tester.pumpAndSettle();
      expect(find.text('Above'), findsNothing);
    });
  }
}
