// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/settings/application/lock_controller.dart';
import 'package:consolarr/features/torrents/data/torrents_prefs.dart';
import 'package:consolarr/features/torrents/torrents_routes.dart';
import 'package:consolarr/src/first_frame.dart';
import 'package:consolarr/src/navigation/destinations.dart';
import 'package:consolarr/src/providers.dart';
import 'package:consolarr/src/router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:observability/observability.dart';

/// Whether the launch work (startup profile, startup server) may run: after
/// the first frame **and** with the app unlocked (or without a lock). While
/// the lock resolves or is on, nothing is read or navigated.
final startupReadyProvider = Provider<bool>(
  (ref) => ref.watch(firstFrameDoneProvider) && !ref.watch(appLockedProvider),
);

/// The profile to make active at launch, or `null` to stay where the app was
/// left. `last` (and a fixed profile that no longer exists) keeps the active
/// profile; a fixed one that exists and is not active is returned.
String? startupProfileToSwitchTo({
  required ProfileStartupMode mode,
  required List<ConnectionProfile> profiles,
  required String activeId,
}) {
  if (mode is! FixedProfile) return null;
  if (mode.profileId == activeId) return null;
  return profiles.any((p) => p.id == mode.profileId) ? mode.profileId : null;
}

/// The launch work, run once per app start by `ConsolarrApp` when
/// [startupReadyProvider] turns true:
///
///  1. Honours `profiles.startup`: switches to the fixed profile (through
///     `ProfileSwitcher`).
///  2. Opens the service of the active profile's startup server, which
///     becomes the active server of its kind. Servers of other profiles are
///     never considered.
///
/// Returns early, touching nothing more, as soon as [alive] says the app is
/// gone or the app locked again (checked after every `await`). Never throws:
/// a failed launch step leaves the app on its dashboard.
Future<void> runStartup(
  ProviderContainer ref, {
  required bool Function() alive,
}) async {
  bool ok() => alive() && !ref.read(appLockedProvider);
  try {
    final repo = ref.read(connectionProfileRepositoryProvider);
    final mode = await repo.watchStartupMode().first;
    if (!ok()) return;
    final profiles = await repo.loadAll();
    if (!ok()) return;
    final active = await repo.loadActive();
    if (!ok()) return;
    final target = startupProfileToSwitchTo(
      mode: mode,
      profiles: profiles,
      activeId: active.id,
    );
    if (target != null) {
      await ref
          .read(profileSwitcherProvider)
          .switchTo(target, source: ProfileSwitchSourceParam.startup);
      if (!ok()) return;
    }

    final servers = await ref.read(serverRepositoryProvider).watchAll().first;
    if (!ok()) return;
    for (final entry in servers) {
      if (!entry.isStartup) continue;
      final kind = entry.profile.kind;
      final route = routeForKind(kind);
      if (route == null) return;
      await ref
          .read(serverRepositoryProvider)
          .setActive(kind, entry.profile.id);
      if (!ok()) return;
      if (route == torrentsRoute) {
        await TorrentsPrefs(ref.read(databaseProvider))
            .writeLiveSelectedKind(kind);
        if (!ok()) return;
      }
      ref.read(routerProvider).go(route);
      return;
    }
  } on Object {
    // A launch step must never break the app: it stays on the dashboard.
  }
}
