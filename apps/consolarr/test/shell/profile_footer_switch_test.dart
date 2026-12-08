// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/shell/presentation/floating_top_bar_scaffold.dart';
import 'package:consolarr/features/shell/presentation/nav_drawer.dart';
import 'package:consolarr/src/router.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import '../settings/profiles_support.dart';
import 'shell_support.dart';

/// Widget state a profile switch must drop (like a search box).
class _Draft extends StatefulWidget {
  const _Draft(this.born);

  final void Function() born;

  @override
  State<_Draft> createState() => _DraftState();
}

class _DraftState extends State<_Draft> {
  @override
  void initState() {
    super.initState();
    widget.born();
  }

  @override
  Widget build(BuildContext context) => const TextField();
}

Future<void> _pumpAll(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  await tester.pumpAndSettle();
}

Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(menuButton);
  await _pumpAll(tester);
  await tester.tap(
    find.descendant(
      of: find.byType(NavDrawerProfileFooter),
      matching: find.byIcon(Icons.unfold_more),
    ),
  );
  await _pumpAll(tester);
}

/// Where the router is.
String _location(GoRouter router) {
  return router.routerDelegate.currentConfiguration.uri.path;
}

void main() {
  late ProfilesEnv env;
  late GoRouter router;
  var born = 0;

  List<String> events() => [
    for (var i = 0; i < env.analytics.events.length; i++)
      if (env.analytics.events[i] != 'servers_screen_viewed')
        '${env.analytics.events[i]} ${env.analytics.parameters[i]}',
  ];

  Future<String> pump(WidgetTester tester) async {
    born = 0;
    env = ProfilesEnv();
    env.disposeAfter(tester);
    applyVariantView(tester, phone);
    await tester.pumpWidget(
      shellApp(
        phone,
        location: '/sonarr',
        servers: allServers,
        storedProfiles: true,
        destinations: stubDestinations(
          screen: (d) => FloatingTopBarScaffold(
            title: 'Screen ${d.id}',
            bodyBuilder: (context, padding) =>
                d.id == 'sonarr' ? _Draft(() => born++) : const SizedBox(),
          ),
        ),
        onRouter: (r) => router = r,
        overrides: [
          ...env.overrides,
          routerProvider.overrideWith((ref) => router),
        ],
      ),
    );
    await _pumpAll(tester);
    final container = env.containerOf(tester);
    env.navigator.onRoot = () => router.go('/');
    return addProfileTo(container, 'Work');
  }

  testWidgets('picking another profile in the sheet switches, closes the '
      'drawer and lands on the dashboard with fresh section state', (
    tester,
  ) async {
    final workId = await pump(tester);
    expect(born, 1);
    await tester.enterText(find.byType(TextField), 'draft text');
    await _openSheet(tester);

    await tester.tap(find.text(shown('Work')));
    await _pumpAll(tester);

    expect(await env.activeId(), workId);
    expect(router.state.uri.path, '/');
    expect(find.byType(GlassDrawer), findsNothing);
    expect(find.byType(GlassSheet), findsNothing);

    // Back in the service: the draft of the old profile is gone.
    router.go('/sonarr');
    await _pumpAll(tester);
    expect(born, 2, reason: 'the section was rebuilt, not brought back');
    expect(find.text('draft text'), findsNothing);
    expect(env.containerOf(tester).read(profileEpochProvider), 1);
    expect(events(), ['servers_profile_switched {source: drawer}']);
  });

  testWidgets('picking the active profile changes nothing', (tester) async {
    await pump(tester);
    await _openSheet(tester);
    await tester.tap(find.text('Default').last);
    await _pumpAll(tester);
    expect(await env.activeId(), 'default');
    expect(env.navigator.roots, 0);
    expect(env.containerOf(tester).read(profileEpochProvider), 0);
    expect(events(), isEmpty);
  });

  testWidgets('with the app locked a switch is refused with the message', (
    tester,
  ) async {
    await pump(tester);
    await _openSheet(tester);
    // The lock comes on while the sheet is open (it closes the drawer).
    env.containerOf(tester).read(lockFlagProvider.notifier).lock(on: true);
    await _pumpAll(tester);

    await tester.tap(find.text(shown('Work')));
    await _pumpAll(tester);

    expect(await env.activeId(), 'default', reason: 'nothing changed');
    expect(env.navigator.roots, 0);
    expect(find.text('Unlock the app to switch profiles'), findsOneWidget);
    expect(events(), isEmpty);
  });

  testWidgets('Manage profiles in the sheet opens the profile manager', (
    tester,
  ) async {
    await pump(tester);
    await _openSheet(tester);
    await tester.tap(find.text('Manage profiles').last);
    await _pumpAll(tester);
    expect(_location(router), '/settings/profiles');
    expect(find.byType(GlassDrawer), findsNothing);
  });

  testWidgets('the Manage profiles entry of the footer opens the manager', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(menuButton);
    await _pumpAll(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(NavDrawerProfileFooter),
        matching: find.text('Manage profiles'),
      ),
    );
    await _pumpAll(tester);
    expect(_location(router), '/settings/profiles');
    expect(find.byType(GlassDrawer), findsNothing);
  });

  testWidgets('closing the drawer after a switch removes the drawer, not a '
      'route that was pushed above it meanwhile', (tester) async {
    await pump(tester);
    await _openSheet(tester);
    final above = UniqueKey();
    final footer = tester.element(find.byType(NavDrawerProfileFooter));
    // The switch completes; a route appears above the drawer before the
    // footer closes it.
    env.navigator.onRoot = () {
      router.go('/');
      unawaited(
        Navigator.of(footer, rootNavigator: true).push<void>(
          MaterialPageRoute<void>(builder: (_) => SizedBox(key: above)),
        ),
      );
    };

    await tester.tap(find.text(shown('Work')));
    await _pumpAll(tester);

    expect(find.byType(GlassDrawer), findsNothing, reason: 'the drawer closed');
    expect(find.byKey(above), findsOneWidget, reason: 'the other route stays');
  });
}
