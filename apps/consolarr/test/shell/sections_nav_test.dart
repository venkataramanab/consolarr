// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/src/navigation/app_section.dart';
import 'package:consolarr/src/providers.dart';
import 'package:consolarr/src/router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';
import 'package:test_harness/test_harness.dart';

import '../servers/ui/support.dart';
import 'shell_support.dart';

List<AppSection> _sections() => [
  AppSection(
    id: 'one',
    path: '/sonarr',
    icon: Icons.tv_outlined,
    selectedIcon: Icons.tv,
    label: (l10n) => 'Section one',
    builder: (context, state) => stubScreen('One'),
    screen: ScreenName.sonarrLibrary,
  ),
  AppSection(
    id: 'two',
    path: '/sonarr/two',
    icon: Icons.calendar_today_outlined,
    selectedIcon: Icons.calendar_today,
    label: (l10n) => 'Section two',
    builder: (context, state) => stubScreen('Two'),
    screen: ScreenName.sonarrCalendar,
    children: [
      GoRoute(
        path: 'deep',
        builder: (context, state) => stubScreen('Deep two'),
      ),
    ],
  ),
];

late GoRouter _router;
late RecordingAnalytics _analytics;

Future<void> _pump(WidgetTester tester) async {
  _analytics = RecordingAnalytics();
  applyVariantView(tester, phone);
  await tester.pumpWidget(
    shellApp(
      phone,
      location: '/sonarr',
      servers: allServers,
      destinations: stubDestinations(sections: {'sonarr': _sections()}),
      onRouter: (r) => _router = r,
      overrides: [
        routerProvider.overrideWith((ref) => _router),
        eventTrackerProvider.overrideWithValue(
          EventTracker(analytics: _analytics, breadcrumbs: Breadcrumbs()),
        ),
      ],
    ),
  );
  await tester.pumpAndSettle();
}

String get _path => _router.state.uri.path;

List<Object> _screens() => [
  for (final p in _analytics.parameters) p['screen']!,
];

Future<void> _openDrawerAndTap(WidgetTester tester, String label) async {
  await tester.tap(menuButton);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('back from a later section returns to the first section with '
      'its pushed page', (tester) async {
    await _pump(tester);
    _router.push('/sonarr/inner');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Section two'));
    await tester.pumpAndSettle();
    expect(_path, '/sonarr/two');

    await _back(tester);
    expect(_path, '/sonarr/inner');
    expect(find.text('Inner sonarr'), findsWidgets);
  });

  testWidgets('a profile switch resets pages pushed in a later section', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.text('Section two'));
    await tester.pumpAndSettle();
    _router.push('/sonarr/two/deep');
    await tester.pumpAndSettle();
    expect(find.text('Deep two'), findsWidgets);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    container.read(profileNavigatorProvider).goToRoot();
    container.read(profileEpochProvider.notifier).bump();
    await tester.pumpAndSettle();
    expect(_path, '/');

    await _openDrawerAndTap(tester, 'Series');
    expect(_path, '/sonarr');
    await tester.tap(find.text('Section two'));
    await tester.pumpAndSettle();
    expect(_path, '/sonarr/two');
    expect(find.text('Deep two'), findsNothing);
  });

  testWidgets('pages of the current profile survive a revisit', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('Section two'));
    await tester.pumpAndSettle();
    _router.push('/sonarr/two/deep');
    await tester.pumpAndSettle();
    await _openDrawerAndTap(tester, 'Dashboard');
    await _openDrawerAndTap(tester, 'Series');
    expect(_path, '/sonarr/two/deep');
  });

  testWidgets('returning to a service reports its section again', (
    tester,
  ) async {
    await _pump(tester);
    expect(_screens(), ['sonarr_library']);

    await _openDrawerAndTap(tester, 'Dashboard');
    await _openDrawerAndTap(tester, 'Series');
    expect(_screens().where((s) => s == 'sonarr_library'), hasLength(2));

    await tester.tap(find.text('Section two'));
    await tester.pumpAndSettle();
    expect(_screens().last, 'sonarr_calendar');
    await _openDrawerAndTap(tester, 'Dashboard');
    await _openDrawerAndTap(tester, 'Series');
    expect(_screens().last, 'sonarr_calendar');
    expect(_screens().where((s) => s == 'sonarr_calendar'), hasLength(2));
  });
}
