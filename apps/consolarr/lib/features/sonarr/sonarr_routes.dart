// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/sonarr/presentation/add/add_series_screen.dart';
import 'package:consolarr/features/sonarr/presentation/detail/series_detail_screen.dart';
import 'package:consolarr/features/sonarr/application/sonarr_session.dart';
import 'package:consolarr/features/sonarr/presentation/sonarr_sections.dart';
import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/navigation/app_section.dart';
import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';

/// Route of the Sonarr area (its first section, the library).
const sonarrRoute = '/sonarr';

/// Relative child paths (under [sonarrRoute]).
const sonarrSeriesChildPath = 'series/:id';
const sonarrAddChildPath = 'add';

/// The series id of a deep link: a plain positive decimal number that fits
/// 32 bits, otherwise `null`. No sign, spaces, hex or leading zeros.
int? parseSeriesId(String? raw) {
  if (raw == null || !RegExp(r'^[1-9][0-9]{0,9}$').hasMatch(raw)) return null;
  final id = int.parse(raw);
  return id <= 0x7fffffff ? id : null;
}

/// In-app deep link to a series (NAV-05): `/sonarr/series/<id>`.
String sonarrSeriesLocation(int id) => '$sonarrRoute/series/$id';

/// In-app link to the add flow, optionally with a search term.
String sonarrAddLocation({String? term}) => term == null || term.isEmpty
    ? '$sonarrRoute/add'
    : Uri(path: '$sonarrRoute/add', queryParameters: {'term': term}).toString();

/// The detail and add screens, as child routes of the Sonarr destination.
///
/// Both are full-screen flows above the shell.
final List<RouteBase> sonarrChildRoutes = [
  GoRoute(
    path: sonarrSeriesChildPath,
    parentNavigatorKey: rootNavigatorKey,
    builder: (context, state) {
      final id = parseSeriesId(state.pathParameters['id']);
      // A malformed id never reaches the server: it is "not found" at once.
      return id == null
          ? const SeriesNotFoundScreen()
          : SeriesDetailScreen(seriesId: id);
    },
  ),
  GoRoute(
    path: sonarrAddChildPath,
    parentNavigatorKey: rootNavigatorKey,
    builder: (context, state) =>
        AddSeriesScreen(initialTerm: state.uri.queryParameters['term']),
  ),
];

/// The sections of Sonarr's bottom bar (NAV-03), in bar order. The first is
/// the service root; the others are routes under it. Series detail and add are
/// child routes of the first section (see [sonarrDestination]).
final List<AppSection> sonarrSections = [
  AppSection(
    id: 'library',
    path: sonarrRoute,
    icon: Icons.video_library_outlined,
    selectedIcon: Icons.video_library,
    label: (l10n) => l10n.sonarrTabLibrary,
    screen: ScreenName.sonarrLibrary,
    builder: (context, state) => const SonarrLibraryScreen(),
  ),
  AppSection(
    id: 'calendar',
    path: '$sonarrRoute/calendar',
    icon: Icons.calendar_month_outlined,
    selectedIcon: Icons.calendar_month,
    label: (l10n) => l10n.sonarrTabCalendar,
    screen: ScreenName.sonarrCalendar,
    builder: (context, state) => const SonarrCalendarScreen(),
  ),
  AppSection(
    id: 'queue',
    path: '$sonarrRoute/queue',
    icon: Icons.downloading_outlined,
    selectedIcon: Icons.downloading,
    label: (l10n) => l10n.sonarrTabQueue,
    screen: ScreenName.sonarrQueue,
    builder: (context, state) => const SonarrQueueScreen(),
  ),
  AppSection(
    id: 'missing',
    path: '$sonarrRoute/missing',
    icon: Icons.search_off_outlined,
    selectedIcon: Icons.search_off,
    label: (l10n) => l10n.sonarrTabMissing,
    screen: ScreenName.sonarrWanted,
    builder: (context, state) => const SonarrMissingScreen(),
  ),
];

/// The location of the section with id [id]; the first section (the service
/// root) for an unknown or malformed id.
String sonarrSectionLocation(String? id) =>
    sonarrSections[sectionIndexForId(sonarrSections, id)].path;

/// Whether Add can be used: a Sonarr server is configured and its connection
/// is resolved (not still loading, not failed). Selects the one bool, so a
/// change that leaves it unchanged rebuilds nothing. The bar has no disabled
/// state, so while it is false Add is left out.
///
/// It reads the session, never the library: the bar must not make a request
/// of its own.
bool _canAdd(WidgetRef ref) =>
    ref.watch(sonarrSessionProvider.select(_hasServer));

bool _hasServer(AsyncValue<Object?> async) =>
    !async.isLoading && !async.hasError && async.value != null;

/// Sonarr: offered once a Sonarr server exists. Its bottom bar holds the four
/// [sonarrSections] and "Add a series" as the primary action.
///
/// Series detail and add are full-screen child routes of the first section
/// (paths relative to [sonarrRoute]).
final sonarrDestination = AppDestination(
  id: 'sonarr',
  route: sonarrRoute,
  icon: Icons.tv_outlined,
  selectedIcon: Icons.tv,
  label: (l10n) => l10n.navSonarr,
  kinds: const {ServiceKind.sonarr},
  screen: ScreenName.sonarrLibrary,
  switcherKind: ServiceKind.sonarr,
  builder: (context, state) => const SonarrLibraryScreen(),
  sections: sonarrSections,
  barLabel: (l10n) => l10n.sonarrBarLabel,
  primaryAction: AppBarAction(
    id: 'add',
    icon: Icons.add,
    label: (l10n) => l10n.sonarrLibraryAddTooltip,
    onPressed: (context, ref) => GoRouter.of(context).push(sonarrAddLocation()),
    enabled: _canAdd,
  ),
  children: sonarrChildRoutes,
);
