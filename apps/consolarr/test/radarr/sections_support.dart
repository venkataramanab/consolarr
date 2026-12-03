// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/radarr/radarr_routes.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/settings/application/lock_controller.dart';
import 'package:consolarr/features/shell/application/shell_providers.dart';
import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/providers.dart';
import 'package:consolarr/src/router.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';
import 'package:test_harness/test_harness.dart';

import '../servers/ui/support.dart';
import 'support.dart';

/// The app lock, switchable by a test.
class LockSwitch extends Notifier<bool> {
  @override
  bool build() => false;

  set locked(bool value) => state = value;
}

final lockSwitchProvider = NotifierProvider<LockSwitch, bool>(LockSwitch.new);

/// The real shell around the real Radarr destination (sections, bar, child
/// routes) and a stub home, with the fake [api] behind the real providers.
///
/// [onRouter] receives the router, [analytics] records every event.
Widget sectionsApp(
  HarnessVariant v,
  FakeRadarrApi api, {
  String location = radarrRoute,
  void Function(GoRouter router)? onRouter,
  RecordingAnalytics? analytics,
  List<ServerEntry>? servers,
  bool includeContext = true,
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
      radarrDestination,
    ],
  );
  addTearDown(router.dispose);
  onRouter?.call(router);
  return ProviderScope(
    overrides: [
      uiServersProvider.overrideWithValue(
        AsyncData(
          servers ?? [entry('a', kind: ServiceKind.radarr, name: 'Example a')],
        ),
      ),
      ...radarrOverrides(
        api,
        includeContext: includeContext,
        appLocked: appLockedProvider.overrideWith(
          (ref) => ref.watch(lockSwitchProvider),
        ),
      ),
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

/// The four section labels, in bar order, in English.
const sectionLabels = ['Library', 'Calendar', 'Queue', 'Missing'];

/// The bar entry with [label] (a section or the Add button).
Finder barItem(String label) => find.descendant(
  of: find.byType(FloatingNavBar),
  matching: find.text(label),
);

/// The bar's primary Add button (the long-press tooltip carries its name).
Finder get addButton => find.descendant(
  of: find.byType(FloatingNavBar),
  matching: find.byWidgetPredicate(
    (w) => w is Tooltip && w.message == 'Add movie',
  ),
);
