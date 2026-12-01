// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/src/navigation/app_destination.dart'
    show rootNavigatorKey;
import 'package:consolarr/src/router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

/// Every path of the app before 0.2.0 and the route pattern that answers it.
/// A path is in the shell (`inShell`) unless it is a full-screen flow.
const _table = <(String, String, bool)>[
  ('/', '/', true),
  ('/sonarr', '/sonarr', true),
  ('/sonarr/series/12', '/sonarr/series/:id', false),
  ('/sonarr/series/abc', '/sonarr/series/:id', false),
  ('/sonarr/add', '/sonarr/add', false),
  ('/sonarr/add?term=example', '/sonarr/add', false),
  ('/radarr', '/radarr', true),
  ('/radarr/movie/7', '/radarr/movie/:id', false),
  ('/radarr/add', '/radarr/add', false),
  ('/torrents', '/torrents', true),
  ('/settings', '/settings', true),
  ('/settings/lock', '/settings/lock', true),
  ('/settings/privacy', '/settings/privacy', true),
  ('/settings/language', '/settings/language', true),
  ('/settings/accessibility', '/settings/accessibility', true),
  ('/settings/diagnostics', '/settings/diagnostics', true),
  ('/settings/diagnostics/preview', '/settings/diagnostics/preview', true),
  ('/settings/diagnostics/check', '/settings/diagnostics/check', true),
  ('/servers', '/servers', true),
  ('/servers/new', '/servers/new', false),
  ('/servers/new?kind=sonarr', '/servers/new', false),
  ('/servers/abc', '/servers/:id', false),
  ('/onboarding', '/onboarding', false),
  ('/about', '/about', false),
];

/// The route that answers the location: the last match, through the shells.
GoRoute _leaf(List<RouteMatchBase> matches) {
  final last = matches.last;
  if (last is ShellRouteMatch) return _leaf(last.matches);
  return last.route as GoRoute;
}

void main() {
  final router = buildRouter();
  tearDownAll(router.dispose);

  for (final (location, pattern, inShell) in _table) {
    test(
      '$location resolves to $pattern${inShell ? '' : ' above the shell'}',
      () {
        final match = router.configuration.findMatch(Uri.parse(location));
        expect(match.isError, isFalse);
        expect(match.fullPath, pattern);
        // A full-screen flow is built by the root navigator, above the shell
        // and its top bar menu; every other path lives in the shell.
        final leaf = _leaf(match.matches);
        expect(leaf.parentNavigatorKey == rootNavigatorKey, !inShell);
      },
    );
  }

  test('a path that never existed is still not found', () {
    for (final location in ['/nowhere', '/sonarr/zzz', '/settings/zzz']) {
      expect(
        router.configuration.findMatch(Uri.parse(location)).isError,
        isTrue,
        reason: location,
      );
    }
  });
}
