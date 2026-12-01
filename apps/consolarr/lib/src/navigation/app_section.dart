// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:l10n/l10n.dart';
import 'package:observability/observability.dart';

/// One section of a service: a destination of the service's own bottom bar
/// and a branch of the service's nested shell router.
///
/// A destination without sections is a single page and has no bar of
/// sections. The first section is the service root: its [path] is the
/// destination's route.
class AppSection {
  const AppSection({
    required this.id,
    required this.path,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.builder,
    this.screen,
    this.children = const [],
  });

  /// Stable identifier within the service, for tests and diagnostics.
  final String id;

  /// The absolute route path of the section (`/sonarr/calendar`).
  final String path;

  final IconData icon;
  final IconData selectedIcon;

  /// The localized label: the ARB accessor for this section's label key.
  final String Function(AppLocalizations l10n) label;

  /// The section's screen.
  final Widget Function(BuildContext context, GoRouterState state) builder;

  /// Reported as `screen_viewed` when the section becomes visible.
  final ScreenName? screen;

  /// Child routes of this section; paths are relative to [path].
  final List<RouteBase> children;
}

/// A button of a service's bottom bar (not a section): for example "Add".
/// It is announced as a button and is never selected.
class AppBarAction {
  const AppBarAction({
    required this.id,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.enabled = _always,
  });

  final String id;
  final IconData icon;

  /// The localized label (an ARB accessor, checked at compile time).
  final String Function(AppLocalizations l10n) label;

  final void Function(BuildContext context, WidgetRef ref) onPressed;

  /// Whether the action can be used now. The bar has no disabled state, so an
  /// action that cannot be used is left out of the bar (and the bar is hidden
  /// when none is left). Read inside `build`, so it may watch providers; it
  /// should `select` the one bool it needs, so a provider's other changes do
  /// not rebuild the service frame.
  final bool Function(WidgetRef ref) enabled;

  static bool _always(WidgetRef ref) => true;
}

/// Where the navigation drawer lists a destination.
enum DrawerPlacement {
  /// With the main destinations, under the header.
  main,

  /// In the last group, after the main destinations (for example Settings).
  footer,

  /// No entry; see `AppDestination.drawerParentId`.
  hidden,
}

/// The section of [sections] whose path is the longest prefix of [location]
/// (a path, not a full URI); the first section when none matches, so an
/// unknown section id never leaves the service without a page. `-1` for no
/// sections.
int sectionIndexForPath(List<AppSection> sections, String location) {
  if (sections.isEmpty) return -1;
  var best = 0;
  var bestLength = -1;
  for (var i = 0; i < sections.length; i++) {
    final path = sections[i].path;
    final matches =
        location == path ||
        location.startsWith(path.endsWith('/') ? path : '$path/');
    if (matches && path.length > bestLength) {
      best = i;
      bestLength = path.length;
    }
  }
  return best;
}

/// The index of the section with id [raw] (for example from a link), or `0`,
/// the first section, for anything else: an unknown id, a null, or text that
/// is not a plain lower-case identifier. Validated like `parseSeriesId`, so
/// untrusted text never reaches a lookup unchecked.
int sectionIndexForId(List<AppSection> sections, String? raw) {
  if (raw == null || !RegExp(r'^[a-z][a-z0-9_]{0,31}$').hasMatch(raw)) {
    return 0;
  }
  final i = sections.indexWhere((s) => s.id == raw);
  return i < 0 ? 0 : i;
}
