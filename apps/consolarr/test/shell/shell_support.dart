// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/shell/application/shell_providers.dart';
import 'package:consolarr/features/shell/presentation/floating_top_bar_scaffold.dart';
import 'package:consolarr/features/torrents/application/torrents_providers.dart';
import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/navigation/app_section.dart';
import 'package:consolarr/src/navigation/destinations.dart';
import 'package:consolarr/src/router.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import '../servers/ui/support.dart';

/// A torrent list that is loaded and reachable, so the bar's actions work.
class LoadedTorrentList extends TorrentListNotifier {
  @override
  Future<TorrentListState> build() async => const TorrentsData(torrents: []);
}

/// The real destinations (real labels, icons, kinds, drawer placement and
/// bars) with stub screens built on the real top bar scaffold.
///
/// [sections] gives a destination (by id) sections: the first one is its
/// root, [screen] builds nothing for it.
///
/// With [realRoutes] a destination's child routes keep their real paths,
/// nesting and navigator (full-screen pages stay above the shell), each
/// built as a stub page named by its location.
List<AppDestination> stubDestinations({
  Widget Function(AppDestination d)? screen,
  Map<String, List<AppSection>> sections = const {},
  bool realRoutes = false,
}) => [
  for (final d in appDestinations)
    AppDestination(
      id: d.id,
      route: d.route,
      icon: d.icon,
      selectedIcon: d.selectedIcon,
      label: d.label,
      kinds: d.kinds,
      screen: d.screen,
      switcherKind: d.switcherKind,
      switcherKinds: d.switcherKinds,
      sections:
          sections[d.id] ??
          [for (final s in d.sections) _stubSection(d, s, screen)],
      primaryAction: d.primaryAction == null
          ? null
          : AppBarAction(
              id: d.primaryAction!.id,
              icon: d.primaryAction!.icon,
              label: d.primaryAction!.label,
              onPressed: (context, ref) {},
            ),
      barActions: d.barActions,
      barLabel: d.barLabel,
      drawerPlacement: d.drawerPlacement,
      drawerParentId: d.drawerParentId,
      children: [
        if (realRoutes) ..._stubTree(d.children),
        GoRoute(
          path: 'inner',
          builder: (context, state) => stubScreen('Inner ${d.id}'),
        ),
        // The profile manager (`/settings/profiles`) under Settings.
        if (d.id == 'settings')
          GoRoute(
            path: 'profiles',
            builder: (context, state) => stubScreen('Profiles'),
          ),
        GoRoute(
          path: 'full',
          parentNavigatorKey: rootNavigatorKey,
          builder: (context, state) => stubScreen('Full ${d.id}'),
        ),
      ],
      builder: (context, state) =>
          screen?.call(d) ?? stubScreen('Screen ${d.id}'),
    ),
];

/// The routes of [routes] with the same paths, nesting and navigators, each
/// built as a stub page.
List<RouteBase> _stubTree(List<RouteBase> routes) => [
  for (final r in routes)
    if (r is GoRoute)
      GoRoute(
        path: r.path,
        parentNavigatorKey: r.parentNavigatorKey,
        builder: (context, state) => stubScreen('Stub ${state.uri.path}'),
        routes: _stubTree(r.routes),
      ),
];

/// A real section (label, icon, path, screen name) with a stub screen: the
/// bar looks as it does in the app, without the service's own providers. The
/// root section shows [screen]'s page when a test gives one.
AppSection _stubSection(
  AppDestination d,
  AppSection s,
  Widget Function(AppDestination d)? screen,
) => AppSection(
  id: s.id,
  path: s.path,
  icon: s.icon,
  selectedIcon: s.selectedIcon,
  label: s.label,
  screen: s.screen,
  builder: (context, state) => s.path == d.route && screen != null
      ? screen(d)
      : stubScreen(
          s.path == d.route ? 'Screen ${d.id}' : 'Screen ${d.id} ${s.id}',
        ),
);

Widget stubScreen(String title) => FloatingTopBarScaffold(
  title: title,
  bodyBuilder: (context, padding) => ListView(
    padding: padding,
    children: [for (var i = 0; i < 30; i++) Text('Row $i of $title')],
  ),
);

ServerEntry server(String id, ServiceKind kind) =>
    entry(id, kind: kind, name: 'Example $id');

List<ServerEntry> get allServers => [
  server('a', ServiceKind.sonarr),
  server('b', ServiceKind.radarr),
  server('c', ServiceKind.qbittorrent),
];

const _defaultProfile = ConnectionProfile(
  id: defaultProfileId,
  name: '',
  sortOrder: 0,
);

/// The app around a router built by [buildRouter]; [router] receives it, so
/// a test can drive navigation.
Widget shellApp(
  HarnessVariant v, {
  String location = '/',
  List<ServerEntry> servers = const [],
  AsyncValue<List<ServerEntry>>? serversAsync,
  Override? serversOverride,
  List<AppDestination>? destinations,
  List<Override> overrides = const [],
  List<ConnectionProfile>? profiles,
  String? activeProfile,
  bool storedProfiles = false,
  void Function(GoRouter router)? onRouter,
  bool reduceMotion = true,
  TorrentListNotifier Function() torrentList = LoadedTorrentList.new,
}) {
  final router = buildRouter(
    initialLocation: location,
    destinations: destinations ?? stubDestinations(),
  );
  addTearDown(router.dispose);
  onRouter?.call(router);
  return ProviderScope(
    overrides: [
      serversOverride ??
          uiServersProvider.overrideWithValue(
            serversAsync ?? AsyncData(servers),
          ),
      torrentListProvider.overrideWith(torrentList),
      // The drawer footer reads the profiles: one built-in profile unless a
      // test gives some, or reads the stored ones (`storedProfiles`).
      if (!storedProfiles) ...[
        profilesProvider.overrideWith(
          (ref) => Stream.value(profiles ?? [_defaultProfile]),
        ),
        activeProfileProvider.overrideWith(
          (ref) => Stream.value(
            (profiles ?? [_defaultProfile]).firstWhere(
              (p) => p.id == (activeProfile ?? defaultProfileId),
            ),
          ),
        ),
      ],
      ...overrides,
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

const phone = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

/// The two sizes, three locales, two text scales and two themes of the
/// accessibility matrix: 24 variants.
final fullMatrix = harnessMatrix(sizes: const [Size(320, 568), Size(412, 915)]);

Finder get menuButton => find.widgetWithIcon(IconButton, Icons.menu);

/// Two stub sections of a service rooted at [root].
List<AppSection> twoSections(String root, {Widget Function(String id)? page}) =>
    [
      AppSection(
        id: 'one',
        path: root,
        icon: Icons.tv_outlined,
        selectedIcon: Icons.tv,
        label: (l10n) => 'Section one',
        builder: (context, state) => page?.call('one') ?? stubScreen('One'),
      ),
      AppSection(
        id: 'two',
        path: '$root/two',
        icon: Icons.calendar_today_outlined,
        selectedIcon: Icons.calendar_today,
        label: (l10n) => 'Section two',
        builder: (context, state) => page?.call('two') ?? stubScreen('Two'),
      ),
    ];
