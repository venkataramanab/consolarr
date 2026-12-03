// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/radarr/application/radarr_providers.dart';
import 'package:consolarr/features/radarr/presentation/add_movie_screen.dart';
import 'package:consolarr/features/radarr/presentation/movie_detail_screen.dart';
import 'package:consolarr/features/radarr/presentation/navigation.dart';
import 'package:consolarr/features/radarr/presentation/radarr_sections.dart';
import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/navigation/app_section.dart';
import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';

/// Route of the Radarr area.
const radarrRoute = '/radarr';

/// The movie id of a deep link: a plain positive decimal number that fits 32
/// bits, otherwise `null`. No sign, spaces, hex or leading zeros.
int? parseMovieId(String? raw) {
  if (raw == null || !RegExp(r'^[1-9][0-9]{0,9}$').hasMatch(raw)) return null;
  final id = int.parse(raw);
  return id <= 0x7fffffff ? id : null;
}

/// The sections of Radarr's bottom bar (NAV-03), in bar order. The first is
/// the service root; the others are routes under it. Detail and add are child
/// routes of the first section (see [radarrDestination]).
final List<AppSection> radarrSections = [
  AppSection(
    id: 'library',
    path: radarrRoute,
    icon: Icons.movie_outlined,
    selectedIcon: Icons.movie,
    label: (l10n) => l10n.radarrTabLibrary,
    screen: ScreenName.radarrLibrary,
    builder: (context, state) => const RadarrLibraryScreen(),
  ),
  AppSection(
    id: 'calendar',
    path: '$radarrRoute/calendar',
    icon: Icons.calendar_month_outlined,
    selectedIcon: Icons.calendar_month,
    label: (l10n) => l10n.radarrTabCalendar,
    screen: ScreenName.radarrCalendar,
    builder: (context, state) => const RadarrCalendarScreen(),
  ),
  AppSection(
    id: 'queue',
    path: '$radarrRoute/queue',
    icon: Icons.downloading_outlined,
    selectedIcon: Icons.downloading,
    label: (l10n) => l10n.radarrTabQueue,
    screen: ScreenName.radarrQueue,
    builder: (context, state) => const RadarrQueueScreen(),
  ),
  AppSection(
    id: 'missing',
    path: '$radarrRoute/missing',
    icon: Icons.find_in_page_outlined,
    selectedIcon: Icons.find_in_page,
    label: (l10n) => l10n.radarrTabMissing,
    screen: ScreenName.radarrMissing,
    builder: (context, state) => const RadarrMissingScreen(),
  ),
];

/// The location of the section with id [id]; the first section (the service
/// root) for an unknown or malformed id.
String radarrSectionLocation(String? id) =>
    radarrSections[sectionIndexForId(radarrSections, id)].path;

/// Whether Add can be used: a Radarr server is configured and its connection
/// is resolved (not still loading, not failed). Selects the one bool, so a
/// change that leaves it unchanged rebuilds nothing. The bar has no disabled
/// state, so while it is false Add is left out.
///
/// It reads the connection, never the library: the bar must not make a
/// request of its own (a link to one movie loads that movie, not the list).
bool _canAdd(WidgetRef ref) =>
    ref.watch(radarrContextProvider.select(_hasServer));

bool _hasServer(AsyncValue<RadarrContext?> async) =>
    !async.isLoading && !async.hasError && async.value != null;

/// Radarr: offered once a Radarr server exists. Its bottom bar holds the four
/// [radarrSections] and "Add movie" as the primary action.
///
/// Detail and add are full-screen child routes of the first section (paths
/// relative to [radarrRoute]); an id that is not a number lands on the "no
/// longer exists" state like a deleted movie (NAV-05).
final radarrDestination = AppDestination(
  id: 'radarr',
  route: radarrRoute,
  icon: Icons.movie_outlined,
  selectedIcon: Icons.movie,
  label: (l10n) => l10n.navRadarr,
  kinds: const {ServiceKind.radarr},
  screen: ScreenName.radarrLibrary,
  switcherKind: ServiceKind.radarr,
  builder: (context, state) => const RadarrLibraryScreen(),
  sections: radarrSections,
  barLabel: (l10n) => l10n.radarrBarLabel,
  primaryAction: AppBarAction(
    id: 'add',
    icon: Icons.add,
    label: (l10n) => l10n.radarrAddMovie,
    onPressed: (context, ref) => openAddMovie(context),
    enabled: _canAdd,
  ),
  children: [
    GoRoute(
      path: 'movie/:id',
      parentNavigatorKey: rootNavigatorKey,
      builder: (context, state) => MovieDetailScreen(
        // An id that can never exist (not a positive 32-bit number) is
        // "no longer exists" at once: -1 never reaches the server.
        movieId: parseMovieId(state.pathParameters['id']) ?? -1,
      ),
    ),
    GoRoute(
      path: 'add',
      parentNavigatorKey: rootNavigatorKey,
      builder: (context, state) =>
          AddMovieScreen(initialTerm: state.uri.queryParameters['term']),
    ),
  ],
);
