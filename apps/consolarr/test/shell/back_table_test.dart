// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:consolarr/features/shell/presentation/app_shell.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

/// One path through the back policy (NAV-04): start at [start], push each of
/// [pushes] in order, then each back must land on the next of [backs]. The
/// last one is always the dashboard root, where back exits.
typedef _Row = (String start, List<String> pushes, List<String> backs);

/// Every back path of the app, as one table. Pushed pages are routes of the
/// real route tree (paths, nesting and navigators), built as stubs.
const List<_Row> _table = [
  // Dashboard root: nothing to go back to.
  ('/', [], []),
  ('/', ['/inner'], ['/']),
  // Service roots go to the dashboard in one step.
  ('/sonarr', [], ['/']),
  ('/radarr', [], ['/']),
  ('/torrents', [], ['/']),
  ('/settings', [], ['/']),
  ('/servers', [], ['/']),
  // A later section goes to the first section, then the dashboard.
  ('/sonarr/calendar', [], ['/sonarr', '/']),
  ('/sonarr/queue', [], ['/sonarr', '/']),
  ('/sonarr/missing', [], ['/sonarr', '/']),
  ('/radarr/calendar', [], ['/radarr', '/']),
  ('/radarr/queue', [], ['/radarr', '/']),
  ('/radarr/missing', [], ['/radarr', '/']),
  // A page pushed in the shell pops first.
  ('/sonarr', ['/sonarr/inner'], ['/sonarr', '/']),
  ('/radarr', ['/radarr/inner'], ['/radarr', '/']),
  ('/torrents', ['/torrents/inner'], ['/torrents', '/']),
  ('/settings', ['/settings/inner'], ['/settings', '/']),
  ('/servers', ['/servers/inner'], ['/servers', '/']),
  ('/sonarr/queue', ['/sonarr/inner'], ['/sonarr/queue', '/sonarr', '/']),
  ('/radarr/queue', ['/radarr/inner'], ['/radarr/queue', '/radarr', '/']),
  // A page pushed in the first section stays under a later section.
  (
    '/sonarr',
    ['/sonarr/inner', '/sonarr/queue'],
    ['/sonarr/inner', '/sonarr', '/'],
  ),
  // A full-screen page above the shell pops first.
  ('/sonarr', ['/sonarr/series/1'], ['/sonarr', '/']),
  ('/sonarr', ['/sonarr/add'], ['/sonarr', '/']),
  ('/sonarr/queue', ['/sonarr/series/1'], ['/sonarr/queue', '/sonarr', '/']),
  ('/radarr', ['/radarr/movie/1'], ['/radarr', '/']),
  ('/radarr', ['/radarr/add'], ['/radarr', '/']),
  ('/radarr/missing', ['/radarr/movie/1'], ['/radarr/missing', '/radarr', '/']),
  ('/torrents', ['/torrents/full'], ['/torrents', '/']),
  // Several pages deep pop one at a time.
  (
    '/sonarr',
    ['/sonarr/series/1', '/sonarr/full'],
    ['/sonarr/series/1', '/sonarr', '/'],
  ),
  // Settings and its children.
  ('/settings', ['/settings/lock'], ['/settings', '/']),
  ('/settings', ['/settings/privacy'], ['/settings', '/']),
  ('/settings', ['/settings/metadata'], ['/settings', '/']),
  ('/settings', ['/settings/profiles'], ['/settings', '/']),
  ('/settings', ['/settings/language'], ['/settings', '/']),
  ('/settings', ['/settings/accessibility'], ['/settings', '/']),
  ('/settings', ['/settings/diagnostics'], ['/settings', '/']),
  (
    '/settings',
    ['/settings/diagnostics', '/settings/diagnostics/preview'],
    ['/settings/diagnostics', '/settings', '/'],
  ),
  (
    '/settings',
    ['/settings/diagnostics', '/settings/diagnostics/check'],
    ['/settings/diagnostics', '/settings', '/'],
  ),
  // Servers and the full-screen flows above the shell.
  ('/servers', ['/servers/new'], ['/servers', '/']),
  ('/servers', ['/servers/new?kind=sonarr'], ['/servers', '/']),
  ('/servers', ['/servers/abc'], ['/servers', '/']),
  ('/settings', ['/about'], ['/settings', '/']),
  ('/', ['/about'], ['/']),
];

String _path(GoRouter router) => router.state.uri.path;

bool _canPop(WidgetTester tester) {
  // A full-screen page above the shell hides it.
  final scopes = find.descendant(
    of: find.byType(AppShell, skipOffstage: false),
    skipOffstage: false,
    matching: find.byWidgetPredicate((w) => w is PopScope, skipOffstage: false),
  );
  return (tester.widgetList(scopes).first as PopScope).canPop;
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<GoRouter> _pump(
  WidgetTester tester,
  String location, {
  HarnessVariant variant = phone,
}) async {
  late GoRouter router;
  applyVariantView(tester, variant);
  await tester.pumpWidget(
    shellApp(
      variant,
      location: location,
      servers: allServers,
      destinations: stubDestinations(realRoutes: true),
      onRouter: (r) => router = r,
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

Future<void> _openDrawer(WidgetTester tester) async {
  await tester.tap(menuButton);
  await tester.pumpAndSettle();
  expect(find.byType(GlassDrawer), findsOneWidget);
}

void main() {
  for (final (start, pushes, backs) in _table) {
    testWidgets('back from $start${pushes.isEmpty ? '' : ' + $pushes'} '
        'lands on $backs', (tester) async {
      final router = await _pump(tester, start);
      for (final p in pushes) {
        unawaited(router.push<void>(p));
        await tester.pumpAndSettle();
      }
      if (pushes.isEmpty && start == '/') {
        expect(_canPop(tester), isTrue);
        return;
      }
      for (final expected in backs) {
        // `canPop` is false until the dashboard root, so the system's
        // back-to-home preview never plays on the way.
        expect(_canPop(tester), isFalse, reason: 'before back to $expected');
        await _back(tester);
        expect(_path(router), expected);
      }
      expect(_path(router), '/');
      expect(_canPop(tester), isTrue, reason: 'the dashboard root exits');
    });
  }

  group('layers above the page close first', () {
    for (final start in ['/', '/sonarr', '/sonarr/queue', '/settings']) {
      testWidgets('the drawer, from $start', (tester) async {
        final router = await _pump(tester, start);
        await _openDrawer(tester);
        await _back(tester);
        expect(find.byType(GlassDrawer), findsNothing);
        expect(_path(router), start);
      });

      testWidgets('a sheet, from $start', (tester) async {
        final router = await _pump(tester, start);
        unawaited(
          showModalBottomSheet<void>(
            context: tester.element(find.byType(AppShell)),
            useRootNavigator: true,
            builder: (context) => const Text('Sheet body'),
          ),
        );
        await tester.pumpAndSettle();
        await _back(tester);
        expect(find.text('Sheet body'), findsNothing);
        expect(_path(router), start);
      });

      testWidgets('a dialog, from $start', (tester) async {
        final router = await _pump(tester, start);
        unawaited(
          showDialog<void>(
            context: tester.element(find.byType(AppShell)),
            builder: (context) => const AlertDialog(title: Text('Dialog')),
          ),
        );
        await tester.pumpAndSettle();
        await _back(tester);
        expect(find.text('Dialog'), findsNothing);
        expect(_path(router), start);
      });
    }

    testWidgets('a sheet over a pushed page leaves the page', (tester) async {
      final router = await _pump(tester, '/sonarr');
      unawaited(router.push<void>('/sonarr/inner'));
      await tester.pumpAndSettle();
      unawaited(
        showModalBottomSheet<void>(
          context: tester.element(find.byType(AppShell)),
          useRootNavigator: true,
          builder: (context) => const Text('Sheet body'),
        ),
      );
      await tester.pumpAndSettle();
      await _back(tester);
      expect(find.text('Sheet body'), findsNothing);
      expect(_path(router), '/sonarr/inner');
    });
  });

  group('predictive back', () {
    // The platform's predictive back reaches the shell as the same pop, but
    // starts only when `canPop` is true: the system plays its back-to-home
    // preview, so `canPop` must already be right when the gesture starts.
    for (final (start, canPop) in <(String, bool)>[
      ('/', true),
      ('/sonarr', false),
      ('/sonarr/queue', false),
      ('/torrents', false),
      ('/settings', false),
      ('/servers', false),
    ]) {
      testWidgets('canPop is $canPop at $start before the gesture', (
        tester,
      ) async {
        await _pump(tester, start);
        expect(_canPop(tester), canPop);
      });
    }

    testWidgets('a pushed page turns canPop off before the gesture', (
      tester,
    ) async {
      final router = await _pump(tester, '/');
      expect(_canPop(tester), isTrue);
      unawaited(router.push<void>('/inner'));
      await tester.pumpAndSettle();
      expect(_canPop(tester), isFalse);
    });

    testWidgets('the system back, started and committed, takes the same '
        'step as a pop', (tester) async {
      final router = await _pump(tester, '/sonarr/queue');
      final binding = tester.binding;
      // A predictive gesture: start, progress, commit.
      for (final call in const [
        ('startBackGesture', 0.0),
        ('updateBackGestureProgress', 0.5),
        ('commitBackGesture', 1.0),
      ]) {
        await binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/backgesture',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(call.$1, <String, Object?>{
              'touchOffset': <double>[5, 100],
              'progress': call.$2,
              'swipeEdge': 0,
            }),
          ),
          (_) {},
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(_path(router), '/sonarr');
    });
  });
}
