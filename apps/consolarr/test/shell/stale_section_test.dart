// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/src/router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'shell_support.dart';

late GoRouter _router;

Future<void> _pump(WidgetTester tester) async {
  applyVariantView(tester, phone);
  await tester.pumpWidget(
    shellApp(
      phone,
      location: '/sonarr',
      servers: allServers,
      destinations: stubDestinations(
        sections: {'sonarr': twoSections('/sonarr')},
      ),
      onRouter: (r) => _router = r,
      overrides: [routerProvider.overrideWith((ref) => _router)],
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _switchProfile(WidgetTester tester) async {
  final container = ProviderScope.containerOf(
    tester.element(find.byType(Scaffold).first),
  );
  container.read(profileNavigatorProvider).goToRoot();
  container.read(profileEpochProvider.notifier).bump();
  await tester.pumpAndSettle();
}

Future<void> _openService(WidgetTester tester) async {
  await tester.tap(menuButton);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Series'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('after a profile switch the first section keeps a page pushed '
      'under the new profile when you leave and return', (tester) async {
    await _pump(tester);
    await _switchProfile(tester);
    await _openService(tester);
    expect(_router.state.uri.path, '/sonarr');

    unawaited(_router.push<void>('/sonarr/inner'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Section two'));
    await tester.pumpAndSettle();
    expect(_router.state.uri.path, '/sonarr/two');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_router.state.uri.path, '/sonarr/inner');
    expect(find.text('Inner sonarr'), findsWidgets);
  });

  testWidgets('entering by a link after a profile switch, the first section '
      'keeps a page pushed under the new profile', (tester) async {
    await _pump(tester);
    _router.go('/');
    await tester.pumpAndSettle();
    await _switchProfile(tester);
    _router.go('/sonarr');
    await tester.pumpAndSettle();
    expect(_router.state.uri.path, '/sonarr');

    unawaited(_router.push<void>('/sonarr/inner'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Section two'));
    await tester.pumpAndSettle();
    expect(_router.state.uri.path, '/sonarr/two');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_router.state.uri.path, '/sonarr/inner');
    expect(find.text('Inner sonarr'), findsWidgets);
  });

  testWidgets('a section of the earlier profile still starts at its root', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.text('Section two'));
    await tester.pumpAndSettle();
    await _switchProfile(tester);
    await _openService(tester);
    // The outer reset shows the first section; the second is still stale.
    expect(_router.state.uri.path, '/sonarr');
    await tester.tap(find.text('Section two'));
    await tester.pumpAndSettle();
    expect(_router.state.uri.path, '/sonarr/two');
  });
}
