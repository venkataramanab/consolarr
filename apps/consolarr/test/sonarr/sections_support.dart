// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/shell/application/shell_providers.dart';
import 'package:consolarr/features/sonarr/application/library_providers.dart';
import 'package:consolarr/features/settings/application/lock_controller.dart';
import 'package:consolarr/features/sonarr/data/sonarr_prefs_store.dart';
import 'package:consolarr/features/sonarr/application/sonarr_providers.dart';
import 'package:consolarr/features/sonarr/application/sonarr_session.dart';
import 'package:consolarr/features/sonarr/application/search_progress.dart';
import 'package:consolarr/features/sonarr/sonarr_routes.dart';
import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/providers.dart';
import 'package:consolarr/src/router.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';
import 'package:test_harness/test_harness.dart';

import '../servers/ui/support.dart';
import 'fakes.dart';
import 'support.dart';
import 'library_harness.dart';

/// The real shell around the real Sonarr destination (sections, bar, child
/// routes) and a stub home, with [api] behind the real providers.
///
/// [onRouter] receives the router, [analytics] records every event.
Widget sonarrSectionsApp(
  HarnessVariant v,
  ScriptedSonarrApi api, {
  String location = sonarrRoute,
  void Function(GoRouter router)? onRouter,
  RecordingAnalytics? analytics,
  List<ServerEntry>? servers,
  Override? session,
  FakeLibraryNotifier? library,
  List<Override> extra = const [],
  bool reduceMotion = true,
}) {
  final router = buildRouter(
    initialLocation: location,
    destinations: [
      AppDestination(
        id: 'home',
        route: '/',
        icon: Icons.home_outlined,
        selectedIcon: Icons.home,
        label: (l) => l.navDashboard,
        builder: (context, state) => const Text('home'),
      ),
      sonarrDestination,
    ],
  );
  addTearDown(router.dispose);
  onRouter?.call(router);
  return ProviderScope(
    overrides: [
      uiServersProvider.overrideWithValue(
        AsyncData(
          servers ?? [entry('a', kind: ServiceKind.sonarr, name: 'Example a')],
        ),
      ),
      // [session] replaces the session of `sonarrTestOverrides`: a provider
      // can be overridden once.
      session ?? _session(api),
      sonarrPrefsStoreProvider.overrideWithValue(MemorySonarrPrefsStore()),
      clockProvider.overrideWithValue(() => DateTime.utc(2026, 5, 1, 12)),
      appLockedProvider.overrideWith((ref) => ref.watch(testAppLockedProvider)),
      seriesLibraryProvider.overrideWith(
        () => library ?? FakeLibraryNotifier(dataState(fakeSeriesList(60))),
      ),
      artworkSourceProvider.overrideWithValue(null),
      libraryRunnerProvider.overrideWithValue(inlineRunner),
      viewModeStoreProvider.overrideWithValue(MemoryViewModeStore()),
      searchPollDelaysProvider.overrideWithValue(const [Duration.zero]),
      if (analytics != null)
        eventTrackerProvider.overrideWithValue(
          EventTracker(analytics: analytics, breadcrumbs: Breadcrumbs()),
        ),
      ...extra,
    ],
    child: harnessApp(
      v,
      ConsolarrEffectsScope(
        reduceMotion: reduceMotion,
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

Override _session(ScriptedSonarrApi api) => sonarrSessionProvider.overrideWith(
  (ref) => SonarrSession(
    api: api,
    serverId: 'srv1',
    cache: MemoryPayloadCache(),
    clock: () => DateTime.utc(2026, 5, 1, 12),
  ),
);

/// A session that stays loading until [gate] completes, then serves [api].
Override gatedSession(ScriptedSonarrApi api, Future<void> gate) =>
    sonarrSessionProvider.overrideWith((ref) async {
      await gate;
      return SonarrSession(
        api: api,
        serverId: 'srv1',
        cache: MemoryPayloadCache(),
        clock: () => DateTime.utc(2026, 5, 1, 12),
      );
    });

/// The four section labels, in bar order, in English.
const sonarrSectionLabels = ['Library', 'Calendar', 'Queue', 'Missing'];

/// The bar entry with [label] (a section or the Add button).
Finder sonarrBarItem(String label) => find.descendant(
  of: find.byType(FloatingNavBar),
  matching: find.text(label),
);

/// The bar's primary Add button (the long-press tooltip carries its name).
Finder get sonarrAddButton => find.descendant(
  of: find.byType(FloatingNavBar),
  matching: find.byWidgetPredicate(
    (w) => w is Tooltip && w.message == 'Add a series',
  ),
);

/// A library notifier that counts how often the library was loaded.
class CountingLibrary extends FakeLibraryNotifier {
  CountingLibrary(super.initial);

  int builds = 0;

  @override
  Future<LibraryState> build() {
    builds++;
    return super.build();
  }
}

/// A scripted API with a library of [n] series and one queue item.
ScriptedSonarrApi sectionsApi({int n = 60}) =>
    ScriptedSonarrApi(seriesResult: Result.ok(fakeSeriesList(n)))
      ..queueResult = Result.ok([fakeQueueItem(1)]);
