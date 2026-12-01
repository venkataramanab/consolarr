// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/shell/presentation/app_shell.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

/// The shell's own `PopScope` is the outermost one under `AppShell`.
bool _canPop(WidgetTester tester) {
  final scopes = find.descendant(
    of: find.byType(AppShell),
    matching: find.byWidgetPredicate((w) => w is PopScope),
  );
  return (tester.widget(scopes.first) as PopScope).canPop;
}

String _path(GoRouter router) => router.state.uri.path;

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<GoRouter> _pump(
  WidgetTester tester,
  String location, {
  bool sections = false,
}) async {
  late GoRouter router;
  applyVariantView(tester, phone);
  await tester.pumpWidget(
    shellApp(
      phone,
      location: location,
      servers: allServers,
      destinations: stubDestinations(
        sections: sections ? {'sonarr': twoSections('/sonarr')} : const {},
      ),
      onRouter: (r) => router = r,
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

void main() {
  testWidgets('back closes the open drawer first', (tester) async {
    final router = await _pump(tester, '/sonarr');
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    expect(find.byType(GlassDrawer), findsOneWidget);
    await _back(tester);
    expect(find.byType(GlassDrawer), findsNothing);
    expect(_path(router), '/sonarr');
  });

  testWidgets('back closes a sheet before anything else', (tester) async {
    final router = await _pump(tester, '/sonarr');
    router.push('/sonarr/inner');
    await tester.pumpAndSettle();
    showModalBottomSheet<void>(
      context: tester.element(find.byType(AppShell)),
      useRootNavigator: true,
      builder: (context) => const Text('Sheet body'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sheet body'), findsOneWidget);
    await _back(tester);
    expect(find.text('Sheet body'), findsNothing);
    expect(_path(router), '/sonarr/inner');
  });

  testWidgets('a pushed page pops before the service root goes to the '
      'dashboard', (tester) async {
    final router = await _pump(tester, '/sonarr');
    router.push('/sonarr/inner');
    await tester.pumpAndSettle();
    expect(_path(router), '/sonarr/inner');
    expect(_canPop(tester), isFalse);
    await _back(tester);
    expect(_path(router), '/sonarr');
    await _back(tester);
    expect(_path(router), '/');
  });

  testWidgets('a full-screen page pops back to the service root', (
    tester,
  ) async {
    final router = await _pump(tester, '/sonarr');
    router.push('/sonarr/full');
    await tester.pumpAndSettle();
    expect(find.text('Full sonarr'), findsWidgets);
    await _back(tester);
    expect(_path(router), '/sonarr');
    expect(find.text('Screen sonarr'), findsOneWidget);
  });

  testWidgets('a service root goes to the dashboard in one step, and the '
      'dashboard root is the only place back may exit', (tester) async {
    final router = await _pump(tester, '/torrents');
    expect(_canPop(tester), isFalse);
    await _back(tester);
    expect(_path(router), '/');
    expect(find.text('Screen home'), findsOneWidget);
    expect(_canPop(tester), isTrue);
  });

  testWidgets('Servers and Settings are service roots too', (tester) async {
    for (final location in ['/servers', '/settings']) {
      final router = await _pump(tester, location);
      expect(_canPop(tester), isFalse, reason: location);
      await _back(tester);
      expect(_path(router), '/', reason: location);
    }
  });

  testWidgets('canPop is true only on the dashboard root, with nothing '
      'pushed', (tester) async {
    final router = await _pump(tester, '/');
    expect(_canPop(tester), isTrue);
    router.push('/inner');
    await tester.pumpAndSettle();
    expect(_canPop(tester), isFalse);
    await _back(tester);
    expect(_canPop(tester), isTrue);
  });

  testWidgets('a non-first section goes to the first section, then to the '
      'dashboard', (tester) async {
    final router = await _pump(tester, '/sonarr/two', sections: true);
    expect(find.text('Two'), findsWidgets);
    expect(_canPop(tester), isFalse);
    await _back(tester);
    expect(_path(router), '/sonarr');
    expect(find.text('One'), findsWidgets);
    await _back(tester);
    expect(_path(router), '/');
  });

  testWidgets('a pushed page in a non-first section pops first', (
    tester,
  ) async {
    final router = await _pump(tester, '/sonarr/two', sections: true);
    router.push('/sonarr/inner');
    await tester.pumpAndSettle();
    await _back(tester);
    expect(_path(router), '/sonarr/two');
    await _back(tester);
    expect(_path(router), '/sonarr');
  });
}
