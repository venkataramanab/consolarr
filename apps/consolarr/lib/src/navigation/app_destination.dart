// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/src/navigation/app_section.dart';
import 'package:core/core.dart';
import 'package:go_router/go_router.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';

/// The root navigator's key: routes that must cover the shell (full-screen
/// flows) set it as their `parentNavigatorKey`.
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// One primary destination of the app (an entry of the navigation drawer and
/// a branch of the shell router). Features contribute their own descriptors
/// (`features/<feature>/<feature>_routes.dart`); `appDestinations` lists them
/// and the router and the bar are both built from that list, so nothing is
/// coupled by position or by an enum.
class AppDestination {
  const AppDestination({
    required this.id,
    required this.route,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.builder,
    this.kinds,
    this.screen,
    this.switcherKind,
    this.switcherKinds,
    this.children = const [],
    this.sections = const [],
    this.primaryAction,
    this.barActions = const [],
    this.barLabel,
    this.drawerPlacement = DrawerPlacement.main,
    this.drawerParentId,
  });

  /// Stable identifier (`home`, `sonarr`, ...), for tests and diagnostics.
  final String id;

  /// The branch's route path (`/sonarr`).
  final String route;

  final IconData icon;
  final IconData selectedIcon;

  /// The localized label: the ARB accessor for this destination's label key
  /// (for example `(l10n) => l10n.navSonarr`), checked at compile time.
  final String Function(AppLocalizations l10n) label;

  /// The branch's screen.
  final Widget Function(BuildContext context, GoRouterState state) builder;

  /// The destination is offered once a server of any of these kinds exists;
  /// `null` means always offered (Home, Servers). The destination of the
  /// branch that is currently open is always shown, so the drawer never
  /// highlights another entry for the screen the user is on.
  final Set<ServiceKind>? kinds;

  /// Reported as `screen_viewed` when the branch becomes visible.
  final ScreenName? screen;

  /// The service kind whose servers the top bar's switcher offers here.
  final ServiceKind? switcherKind;

  /// Several kinds whose servers the switcher lists together (torrents). When
  /// set it wins over [switcherKind].
  final Set<ServiceKind>? switcherKinds;

  /// The kinds the switcher offers here (empty: no switcher).
  Set<ServiceKind> get effectiveSwitcherKinds =>
      switcherKinds ?? {if (switcherKind != null) switcherKind!};

  /// Child routes of this branch. Paths are relative to [route] (for example
  /// `series/:id`). A child renders inside the shell; a
  /// full-screen flow sets `parentNavigatorKey: rootNavigatorKey`.
  final List<RouteBase> children;

  /// The sections of a service with its own bottom bar. Empty: a single page
  /// without a bar of sections. The first section is the service root; its
  /// path equals [route], and [children] belong to it.
  final List<AppSection> sections;

  /// The filled trailing button of the bar of sections (for example "Add").
  final AppBarAction? primaryAction;

  /// The buttons of an action-only bar, for a destination without sections
  /// (for example Torrents). Ignored when [sections] is not empty.
  final List<AppBarAction> barActions;

  /// The localized name of the bottom bar, announced when a screen reader
  /// enters it (for example "Torrent actions"). Optional.
  final String Function(AppLocalizations l10n)? barLabel;

  /// Where the drawer lists this destination.
  final DrawerPlacement drawerPlacement;

  /// For a hidden destination: the id of the destination the drawer
  /// highlights while this one is open (Servers highlights Settings).
  final String? drawerParentId;

  /// Whether the destination has a bottom bar of its own.
  bool get hasBar =>
      sections.isNotEmpty || primaryAction != null || barActions.isNotEmpty;

  /// Whether this destination serves servers of [kind].
  bool servesKind(ServiceKind kind) => kinds?.contains(kind) ?? false;
}

/// The `AppStateRows` key under which the server switcher of the destination
/// [destinationId] remembers the chosen kind. The shell and the feature that
/// reads the choice both use this.
String selectedKindKeyFor(String destinationId) =>
    '$destinationId.selected_kind';
