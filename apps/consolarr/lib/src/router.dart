// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/about/about_screen.dart';
import 'package:consolarr/features/dashboard/dashboard_routes.dart';
import 'package:consolarr/features/servers/presentation/onboarding_screen.dart';
import 'package:consolarr/features/servers/presentation/server_editor_screen.dart';
import 'package:consolarr/features/servers/presentation/servers_routes.dart';
import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/shell/presentation/app_shell.dart';
import 'package:consolarr/features/shell/presentation/service_shell.dart';
import 'package:consolarr/features/sonarr/sonarr_routes.dart';
import 'package:consolarr/features/torrents/torrents_routes.dart';
import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/navigation/destinations.dart';
import 'package:consolarr/src/navigation/section_shells.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// Route paths of the flows above the shell. The shell's own branches are
/// described by `appDestinations` (see `lib/src/navigation`).
abstract final class AppRoutes {
  static const home = homeRoute;
  static const sonarr = sonarrRoute;
  static const torrents = torrentsRoute;
  static const servers = ServersRoutes.list;
  static const serverNew = '/servers/new';
  static String serverEdit(String id) => '/servers/${Uri.encodeComponent(id)}';
  static const onboarding = '/onboarding';
  static const about = '/about';
}

/// Builds the app router. Exposed for tests. The shell branches come from
/// [destinations] (default: `appDestinations`), in that order.
GoRouter buildRouter({
  String initialLocation = AppRoutes.home,
  List<AppDestination>? destinations,
}) {
  final all = destinations ?? appDestinations;
  final sectionShells = SectionShells();
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(
          navigationShell: shell,
          destinations: all,
          sectionShells: sectionShells,
        ),
        branches: [
          for (final d in all)
            StatefulShellBranch(routes: _routesOf(d, sectionShells)),
        ],
      ),
      // Full-screen flows above the shell: the editor hides the bar so the
      // secure-flagged form has the whole window.
      GoRoute(
        path: AppRoutes.serverNew,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => ServerEditorScreen(
          initialKind: _kindFrom(state.uri.queryParameters['kind']),
        ),
      ),
      GoRoute(
        path: '/servers/:id',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) =>
            ServerEditorScreen(serverId: state.pathParameters['id']),
      ),
      GoRoute(
        path: AppRoutes.onboarding,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const OnboardingScreen(),
      ),
      GoRoute(
        path: AppRoutes.about,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const AboutScreen(),
      ),
    ],
    navigatorKey: rootNavigatorKey,
  );
}

/// A page of a branch is keyed by the profile epoch, so a profile switch
/// drops its widget state (search text, scroll position).
Widget _epochKeyed(Widget Function(BuildContext) child) => Consumer(
  builder: (context, ref, _) => KeyedSubtree(
    key: ValueKey<int>(ref.watch(profileEpochProvider)),
    child: child(context),
  ),
);

/// The routes of one outer branch. A destination with sections gets a nested
/// shell (a branch per section, built by `ServiceShell`); a single page with a
/// bar is wrapped in the same frame; any other is the page itself.
List<RouteBase> _routesOf(AppDestination d, SectionShells sectionShells) {
  if (d.sections.isEmpty) {
    return [
      GoRoute(
        path: d.route,
        builder: (context, state) {
          final page = _epochKeyed((context) => d.builder(context, state));
          return d.hasBar ? ServiceShell(destination: d, child: page) : page;
        },
        routes: d.children,
      ),
    ];
  }
  return [
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => ServiceShell(
        destination: d,
        sectionShell: shell,
        sectionShells: sectionShells,
        child: shell,
      ),
      branches: [
        for (var i = 0; i < d.sections.length; i++)
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: d.sections[i].path,
                builder: (context, state) => _epochKeyed(
                  (context) => d.sections[i].builder(context, state),
                ),
                // The destination's child routes (detail, add) belong to the
                // first section, the service root.
                routes: [if (i == 0) ...d.children, ...d.sections[i].children],
              ),
            ],
          ),
      ],
    ),
  ];
}

ServiceKind? _kindFrom(String? name) {
  if (name == null) return null;
  for (final k in ServiceKind.values) {
    if (k.name == name) return k;
  }
  return null;
}

/// The router, created lazily on first read (the first frame).
final routerProvider = Provider<GoRouter>((ref) {
  final router = buildRouter();
  ref.onDispose(router.dispose);
  return router;
});
