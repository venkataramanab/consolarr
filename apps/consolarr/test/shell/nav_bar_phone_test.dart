// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:ui' show Tristate;

import 'package:consolarr/features/shell/application/shell_providers.dart';
import 'package:consolarr/features/shell/presentation/floating_top_bar_scaffold.dart';
import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/navigation/destinations.dart';
import 'package:consolarr/src/router.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import '../servers/ui/support.dart';

/// The real destinations (real labels and icons) with stub screens.
List<AppDestination> _real() => [
  for (final d in appDestinations)
    AppDestination(
      id: d.id,
      route: d.route,
      icon: d.icon,
      selectedIcon: d.selectedIcon,
      label: d.label,
      kinds: d.kinds,
      builder: (context, state) => FloatingTopBarScaffold(
        title: 'Screen ${d.id}',
        bodyBuilder: (context, padding) => ListView(
          padding: padding,
          children: [for (var i = 0; i < 30; i++) Text('Row $i')],
        ),
      ),
    ),
];

Widget _app(HarnessVariant v, {required String location}) {
  final router = buildRouter(initialLocation: location, destinations: _real());
  addTearDown(router.dispose);
  final servers = [
    entry('a', kind: ServiceKind.sonarr, name: 'Example a'),
    entry('b', kind: ServiceKind.radarr, name: 'Example b'),
    entry('c', kind: ServiceKind.qbittorrent, name: 'Example c'),
  ];
  return ProviderScope(
    overrides: [uiServersProvider.overrideWithValue(AsyncData(servers))],
    child: harnessApp(
      v,
      ConsolarrEffectsScope(
        reduceMotion: true,
        child: Router<Object>(
          routerDelegate: router.routerDelegate,
          routeInformationParser: router.routeInformationParser,
          routeInformationProvider: router.routeInformationProvider,
          backButtonDispatcher: RootBackButtonDispatcher(),
        ),
      ),
    ),
  );
}

const _phone = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

void main() {
  testWidgets('360x800 at 1.0: every real nav label is fully readable', (
    tester,
  ) async {
    applyVariantView(tester, _phone);
    await tester.pumpWidget(_app(_phone, location: '/radarr'));
    await tester.pumpAndSettle();
    final bar = tester.widget<FloatingNavBar>(find.byType(FloatingNavBar));
    expect(bar.destinations.length, greaterThanOrEqualTo(5));
    // The owner keeps the long name: it is not shortened to fit.
    expect(bar.destinations.first.label, 'Dashboard');
    for (final d in bar.destinations) {
      final finder = find.descendant(
        of: find.byType(FloatingNavBar),
        matching: find.text(d.label),
      );
      expect(finder, findsOneWidget);
      final paragraph = tester.renderObject<RenderParagraph>(finder);
      expect(paragraph.didExceedMaxLines, isFalse, reason: d.label);
      // Rendered at (nearly) its natural size, not squeezed.
      final fitted = tester.getSize(
        find.ancestor(of: finder, matching: find.byType(FittedBox)).first,
      );
      expect(
        fitted.width,
        greaterThanOrEqualTo(tester.getSize(finder).width * 0.98),
        reason: '${d.label} is squeezed',
      );
    }
    expectNoFrameworkExceptions(tester);
  });

  for (final c in [
    (const Size(360, 800), 1.15, 'en'),
    (const Size(360, 800), 1.0, 'ar'),
    (const Size(320, 568), 1.0, 'en'),
  ]) {
    testWidgets('${c.$1.width.toInt()}dp ${c.$3} x${c.$2}: every real label '
        'is shown whole', (tester) async {
      final v = HarnessVariant(
        size: c.$1,
        textScale: c.$2,
        locale: Locale(c.$3),
        brightness: Brightness.dark,
      );
      applyVariantView(tester, v);
      await tester.pumpWidget(_app(v, location: '/radarr'));
      await tester.pumpAndSettle();
      final bar = tester.widget<FloatingNavBar>(find.byType(FloatingNavBar));
      expect(bar.destinations.length, 6);
      for (final d in bar.destinations) {
        final finder = find.descendant(
          of: find.byType(FloatingNavBar),
          matching: find.text(d.label),
        );
        expect(finder, findsOneWidget, reason: '${d.label} not shown');
        expect(
          tester.renderObject<RenderParagraph>(finder).didExceedMaxLines,
          isFalse,
          reason: d.label,
        );
      }
      expectNoFrameworkExceptions(tester);
    });
  }

  testWidgets('semantics: only the open tab is selected, none carries a '
      '"Selected" hint', (tester) async {
    final handle = tester.ensureSemantics();
    applyVariantView(tester, _phone);
    await tester.pumpWidget(_app(_phone, location: '/radarr'));
    await tester.pumpAndSettle();
    final bar = tester.widget<FloatingNavBar>(find.byType(FloatingNavBar));
    var selectedCount = 0;
    for (var i = 0; i < bar.destinations.length; i++) {
      final node = tester.getSemantics(
        find.descendant(
          of: find.byType(FloatingNavBar),
          matching: find.text(bar.destinations[i].label),
        ),
      );
      final isSelected = node.flagsCollection.isSelected == Tristate.isTrue;
      if (isSelected) selectedCount++;
      expect(isSelected, i == bar.selectedIndex, reason: node.label);
      expect(node.label, bar.destinations[i].label);
      expect(node.hint, isEmpty);
    }
    expect(selectedCount, 1);
    handle.dispose();
  });

  testWidgets('full matrix: six tabs, no overflow, accessible', (tester) async {
    await pumpMatrix(
      tester,
      (v) => _app(v, location: '/radarr'),
      variants: harnessMatrix(),
      verify: (v) async {
        final texts = find.descendant(
          of: find.byType(FloatingNavBar),
          matching: find.byType(Text),
        );
        // Labels are all shown whole or all hidden (icons only).
        final dest = tester
            .widget<FloatingNavBar>(find.byType(FloatingNavBar))
            .destinations;
        expect(texts.evaluate().length, anyOf(0, dest.length), reason: '$v');
        for (final e in texts.evaluate()) {
          final p = tester.renderObject<RenderParagraph>(
            find.byWidget(e.widget),
          );
          expect(p.didExceedMaxLines, isFalse, reason: '$v');
        }
        await expectAccessible(tester);
      },
    );
  });

  testWidgets('golden: nav bar on a 360x800 phone (en, dark, 1.0)', (
    tester,
  ) async {
    applyVariantView(tester, _phone);
    await tester.pumpWidget(_app(_phone, location: '/radarr'));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/shell_nav_en_dark_360x800.png'),
    );
  });
}
