// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:go_router/go_router.dart';

/// The nested shells of the services that have sections, by destination id,
/// so the outer shell (back handling, screen reporting) can reach a service's
/// section navigation without owning it.
///
/// A service's `ServiceShell` attaches its nested shell here; the router
/// creates one registry and hands it to both shells.
///
/// It also tracks which sections of a service belong to an earlier profile: a
/// profile switch marks them all, and the next visit to a marked section
/// starts at its root instead of restoring the old profile's pages.
class SectionShells {
  final Map<String, StatefulNavigationShell> _shells = {};
  final Map<String, Set<int>> _stale = {};

  /// Registers the latest nested shell of the service [id].
  void attach(String id, StatefulNavigationShell shell) => _shells[id] = shell;

  /// Forgets [shell] if it is still the one registered for [id].
  void detach(String id, StatefulNavigationShell shell) {
    if (_shells[id] == shell) {
      _shells.remove(id);
      _stale.remove(id);
    }
  }

  /// The index of the section the service [id] shows, `null` while its nested
  /// shell does not exist (not visited yet).
  int? currentIndex(String id) => _shells[id]?.currentIndex;

  /// Marks every section of [id] as belonging to an earlier profile.
  void markAllStale(String id, int count) {
    if (!_shells.containsKey(id)) return;
    _stale[id] = {for (var i = 0; i < count; i++) i};
  }

  /// Marks section [index] of [id] as current-profile: that section shows its
  /// root path now (the outer shell reset the service to its first section,
  /// or a link or tap opened the section at its root), so nothing of an
  /// earlier profile is left in it and a page pushed there now must survive
  /// leaving the section and coming back.
  void markFresh(String id, int index) => _stale[id]?.remove(index);

  /// Goes to section [index] of [id], keeping the section's own page stack,
  /// unless it is the current section (a second tap returns to its root) or
  /// belongs to an earlier profile (then it starts at its root). Returns
  /// `false` when the service has no nested shell.
  bool goTo(String id, int index) {
    final shell = _shells[id];
    if (shell == null) return false;
    final stale = _stale[id]?.remove(index) ?? false;
    shell.goBranch(
      index,
      initialLocation: index == shell.currentIndex || stale,
    );
    return true;
  }
}
