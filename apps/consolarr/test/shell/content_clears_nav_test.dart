// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/radarr/presentation/radarr_sections.dart';
import 'package:consolarr/features/radarr/radarr_routes.dart';
import 'package:consolarr/features/sonarr/presentation/home/sonarr_home_screen.dart';
import 'package:consolarr/features/shell/application/shell_providers.dart';
import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/navigation/app_section.dart';
import 'package:consolarr/src/navigation/destinations.dart';
import 'package:consolarr/src/router.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import '../radarr/support.dart' hide fakeQueueItem;
import '../radarr/support.dart' as radarr show fakeQueueItem;
import '../servers/ui/support.dart';
import '../sonarr/fakes.dart';
import '../sonarr/support.dart' show fakeSeries;

/// The real shell (real bar, measured inset) around the real Radarr screen;
/// the other services get a stand-in action bar.
Widget _app(
  HarnessVariant v,
  FakeRadarrApi api, {
  String id = 'radarr',
  Widget Function() screen = RadarrLibraryScreen.new,
  ServiceKind kind = ServiceKind.radarr,
  List<Override> extra = const [],
  String? location,
}) {
  final destinations = [
    for (final d in appDestinations)
      // Radarr has its own bar of sections: the real destination is used.
      if (d.id == id && id == 'radarr')
        radarrDestination
      else if (d.id == id)
        AppDestination(
          id: d.id,
          route: d.route,
          icon: d.icon,
          selectedIcon: d.selectedIcon,
          label: d.label,
          kinds: d.kinds,
          // The service screens get their bar of sections in later work; a
          // stand-in action bar keeps the same floating bar under them, so
          // the content inset stays covered.
          barActions: [
            AppBarAction(
              id: 'stand_in',
              icon: Icons.add,
              label: (l10n) => l10n.shellActionAdd,
              onPressed: (context, ref) {},
            ),
          ],
          builder: (context, state) => screen(),
        )
      else
        AppDestination(
          id: d.id,
          route: d.route,
          icon: d.icon,
          selectedIcon: d.selectedIcon,
          label: d.label,
          kinds: d.kinds,
          builder: (context, state) => const SizedBox(),
        ),
  ];
  final router = buildRouter(
    initialLocation:
        location ?? appDestinations.firstWhere((d) => d.id == id).route,
    destinations: destinations,
  );
  addTearDown(router.dispose);
  final servers = [entry('a', kind: kind, name: 'Example a')];
  return ProviderScope(
    overrides: [
      uiServersProvider.overrideWithValue(AsyncData(servers)),
      if (id == 'radarr') ...radarrOverrides(api),
      ...extra,
    ],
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

/// Top of the floating bar's glass pill: content must end above it.
double _barTop(WidgetTester tester) =>
    tester.getRect(find.byType(GlassBar).last).top;

/// Lowest bottom of any text or chip of the page body that is on screen.
String lowestText = '';

double _lowestContent(WidgetTester tester) {
  var lowest = 0.0;
  final bar = find.byType(FloatingNavBar);
  for (final e in find.byType(Text).evaluate()) {
    final finder = find.byWidget(e.widget);
    if (find.descendant(of: bar, matching: finder).evaluate().isNotEmpty) {
      continue;
    }
    if (finder.hitTestable().evaluate().isEmpty) continue;
    final rect = tester.getRect(finder.first);
    if (rect.bottom > lowest) {
      lowest = rect.bottom;
      lowestText = (e.widget as Text).data ?? '?';
    }
  }
  return lowest;
}

Future<void> _toEnd(WidgetTester tester) async {
  // Every vertical scroll view of the page, innermost first (an empty state
  // is a scroll view inside the page's own).
  final vertical = find.byWidgetPredicate(
    (w) => w is Scrollable && w.axis == Axis.vertical,
  );
  for (var pass = 0; pass < 14; pass++) {
    for (final e in vertical.evaluate().toList().reversed) {
      final finder = find.byWidget(e.widget);
      if (finder.hitTestable().evaluate().isEmpty) continue;
      await tester.drag(finder, const Offset(0, -2000), warnIfMissed: false);
      await tester.pumpAndSettle();
    }
  }
}

/// Sizes, scales and locales the content must clear the bar in: the phone
/// of the device test, the smallest phone and a large one.
final _variants = harnessMatrix(
  sizes: const [Size(320, 568), Size(360, 800), Size(412, 915)],
  brightnesses: const [Brightness.dark],
);

/// Swipes the section pager to page [index] (the strip of tabs builds its
/// chips lazily, so a chip may not exist at 320dp).
Future<void> _goToPage(WidgetTester tester, HarnessVariant v, int index) async {
  for (var i = 0; i < index; i++) {
    await tester.fling(
      find.byType(PageView),
      Offset(v.isRtl ? 600 : -600, 0),
      2000,
    );
    await tester.pumpAndSettle();
  }
}

void _insets(WidgetTester tester) {
  tester.view
    ..viewPadding = const FakeViewPadding(bottom: 24)
    ..padding = const FakeViewPadding(bottom: 24);
  addTearDown(tester.view.resetViewPadding);
  addTearDown(tester.view.resetPadding);
}

/// Scrolled to its end (an empty state that fits does not move), the page's
/// last text sits above the bar. While scrolling, a list runs behind the
/// glass bar by design.
Future<void> _expectClears(WidgetTester tester, HarnessVariant v) async {
  final top = _barTop(tester);
  await _toEnd(tester);
  expect(
    _lowestContent(tester),
    lessThanOrEqualTo(top),
    reason: 'at the end in $v: content behind the bar ($lowestText)',
  );
}

void main() {
  const radarrTabs = ['library', 'calendar', 'queue', 'missing'];
  for (final (index, tab) in radarrTabs.indexed) {
    for (final populated in [false, true]) {
      testWidgets('Radarr $tab ${populated ? 'with rows' : 'empty'}: content '
          'clears the floating bar in every variant', (tester) async {
        for (final v in _variants) {
          _insets(tester);
          final api = FakeRadarrApi(
            moviesResult: Result.ok(
              populated
                  ? [
                      for (var i = 0; i < 40; i++)
                        fakeMovie(
                          i + 1,
                          title: 'Example Movie $i',
                          hasFile: false,
                        ),
                    ]
                  : const [],
            ),
          );
          if (populated) {
            api.calendarResult = Result.ok([
              for (var i = 0; i < 40; i++)
                fakeMovie(
                  i + 1,
                  title: 'Example Movie $i',
                  digital: DateTime.utc(2026, 5, 1 + i % 20),
                ),
            ]);
            api.queueResult = Result.ok([
              for (var i = 0; i < 30; i++)
                radarr.fakeQueueItem(
                  i + 1,
                  movieId: i + 1,
                  title: 'Example.Movie.$i',
                ),
            ]);
          }
          applyVariantView(tester, v);
          await tester.pumpWidget(
            KeyedSubtree(
              key: ValueKey(v.label),
              child: _app(v, api, location: radarrSections[index].path),
            ),
          );
          await tester.pumpAndSettle();
          await _expectClears(tester, v);
          expectNoFrameworkExceptions(tester, context: v.label);
        }
      });
    }
  }

  const sonarrTabs = ['library', 'calendar', 'queue', 'missing'];
  for (final tab in sonarrTabs) {
    for (final populated in [false, true]) {
      testWidgets('Sonarr $tab ${populated ? 'with rows' : 'empty'}: content '
          'clears the floating bar in every variant', (tester) async {
        for (final v in _variants) {
          _insets(tester);
          final api = ScriptedSonarrApi();
          if (populated) {
            api
              ..calendarResult = Result.ok([
                for (var i = 0; i < 40; i++) _episode(i + 1, 1 + i % 20),
              ])
              ..queueResult = Result.ok([
                for (var i = 0; i < 30; i++)
                  fakeQueueItem(i + 1, title: 'Example.Show.$i'),
              ]);
          }
          applyVariantView(tester, v);
          await tester.pumpWidget(
            KeyedSubtree(
              key: ValueKey(v.label),
              child: _app(
                v,
                FakeRadarrApi(),
                id: 'sonarr',
                screen: () => const SonarrHomeScreen(),
                kind: ServiceKind.sonarr,
                extra: sonarrTestOverrides(api),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await _goToPage(tester, v, sonarrTabs.indexOf(tab));
          await _expectClears(tester, v);
          expectNoFrameworkExceptions(tester, context: v.label);
        }
      });
    }
  }
}

SonarrEpisode _episode(int id, int day) => SonarrEpisode(
  id: id,
  seriesId: id,
  seasonNumber: 1,
  episodeNumber: 2,
  title: 'Example Episode $id',
  airDateUtc: DateTime.utc(2026, 5, day, 12),
  monitored: true,
  hasFile: false,
  series: fakeSeries(id),
);
