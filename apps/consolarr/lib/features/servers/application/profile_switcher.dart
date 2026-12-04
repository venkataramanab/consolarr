// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/application/server_connection.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/settings/application/lock_controller.dart';
import 'package:consolarr/features/torrents/data/torrents_prefs.dart';
import 'package:consolarr/shared/logging/log_events.dart';
import 'package:consolarr/src/providers.dart';
import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:observability/observability.dart';

/// How a [ProfileSwitcher.switchTo] call ended.
enum ProfileSwitchResult {
  /// The profile is now active and everything profile-scoped was dropped.
  switched,

  /// The profile already was the active one: nothing changed.
  alreadyActive,

  /// No profile has that id: nothing changed.
  unknownProfile,

  /// The app is locked (or its lock is still resolving). A switch is
  /// **refused**, never deferred: a deferred one would run later without the
  /// user's say-so. Nothing changed; the caller may offer it again after the
  /// unlock.
  locked,

  /// A later call arrived before this one ran: only the last request in a
  /// quick series is carried out, so the earlier targets never become active.
  superseded,
}

/// The seam through which a switch returns to the dashboard root. The router
/// is behind it, so the navigation work (A-series) changes one class.
abstract interface class ProfileNavigator {
  /// Shows the dashboard root of the app.
  void goToRoot();
}

/// Switches the active connection profile and drops everything that belonged
/// to the old one. The one entry point for the profile manager and the drawer.
///
/// What a switch does, in order:
///  1. Refuses while the app is locked ([ProfileSwitchResult.locked]).
///  2. In one transaction: hands the per-profile torrent kind over and
///     writes `profiles.active` once.
///  3. Drops every kind's connection at once, so the old clients close with
///     `force: true` (session cookie, token and session id go with the old
///     torrent client) and requests in flight are cancelled; each notifier's
///     generation counter then ignores what they would have answered.
///  4. Clears the decoded and live images.
///  5. Bumps `profileEpochProvider` (a branch that sees a newer epoch than the
///     one it last showed resets on its next visit) and navigates to the root.
///  6. Logs `profile_switch` (a count bucket, never a name, id or host) and
///     reports `servers_profile_switched` with the closed [source] only.
///
/// Calls run one at a time, and only the last of a quick series is carried
/// out.
class ProfileSwitcher {
  ProfileSwitcher(this._ref);

  final Ref _ref;
  int _ticket = 0;
  Future<void> _tail = Future<void>.value();

  /// Makes [id] the active profile. Never throws for a refused switch: the
  /// result says why nothing happened. [source] says where the request came
  /// from and is the only thing the usage event carries; callers other than
  /// the profile manager (the drawer, the startup choice) pass their own.
  Future<ProfileSwitchResult> switchTo(
    String id, {
    ProfileSwitchSourceParam source = ProfileSwitchSourceParam.settings,
  }) {
    final ticket = ++_ticket;
    final run = _tail.then((_) => _run(id, ticket, source));
    _tail = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  bool _stale(int ticket) => ticket != _ticket || !_ref.mounted;

  Future<ProfileSwitchResult> _run(
    String id,
    int ticket,
    ProfileSwitchSourceParam source,
  ) async {
    if (_stale(ticket)) return ProfileSwitchResult.superseded;
    if (_ref.read(appLockedProvider)) return ProfileSwitchResult.locked;
    final repo = _ref.read(connectionProfileRepositoryProvider);
    final profiles = await repo.loadAll();
    if (!profiles.any((p) => p.id == id)) {
      return ProfileSwitchResult.unknownProfile;
    }
    final current = await repo.loadActive();
    if (current.id == id) return ProfileSwitchResult.alreadyActive;
    // Checked again after the reads: the lock can engage while they run.
    if (_stale(ticket)) return ProfileSwitchResult.superseded;
    if (_ref.read(appLockedProvider)) return ProfileSwitchResult.locked;

    final db = _ref.read(databaseProvider);
    final prefs = TorrentsPrefs(db);
    await db.transaction(() async {
      await prefs.saveSelectedKindOf(current.id);
      await repo.setActive(id);
      await prefs.restoreSelectedKindOf(id);
    });
    if (!_ref.mounted) return ProfileSwitchResult.switched;
    _handOver(profiles: profiles.length);
    unawaited(
      _ref
          .read(eventTrackerProvider)
          .track(ServersProfileSwitchedEvent(source: source)),
    );
    return ProfileSwitchResult.switched;
  }

  /// Deletes [id] like `ConnectionProfileRepository.delete`. When it was the
  /// active profile, the fallback becomes active and everything a switch drops
  /// is dropped too (the repository already moved the live torrent kind to the
  /// fallback's own choice, in the same transaction). Queued behind running
  /// switches and deletes. Never hands over for a refused delete or for a
  /// profile that was not active.
  ///
  /// Refused while the app is locked ([ProfileDeleteOutcome.locked]), like a
  /// switch, and checked again after the async read. A disposed switcher
  /// answers [ProfileDeleteOutcome.cancelled] and touches nothing.
  ///
  /// Whether the profile was the active one is reported by the repository
  /// from inside the delete transaction, so a switch that lands meanwhile
  /// cannot make it stale.
  Future<ProfileDeleteOutcome> deleteProfile(
    String id,
    ProfileDeletion servers,
  ) {
    final run = _tail.then((_) => _delete(id, servers));
    _tail = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  Future<ProfileDeleteOutcome> _delete(
    String id,
    ProfileDeletion servers,
  ) async {
    if (!_ref.mounted) return ProfileDeleteOutcome.cancelled;
    if (_ref.read(appLockedProvider)) return ProfileDeleteOutcome.locked;
    final repo = _ref.read(connectionProfileRepositoryProvider);
    final remembered = await repo.loadAll();
    // Checked again after the read: the lock can engage, or the provider can
    // go away, while it runs. Nothing has been deleted yet.
    if (!_ref.mounted) return ProfileDeleteOutcome.cancelled;
    if (_ref.read(appLockedProvider)) return ProfileDeleteOutcome.locked;
    if (!remembered.any((p) => p.id == id)) {
      return ProfileDeleteOutcome.unknownProfile;
    }
    final result = await repo.deleteWithResult(id, servers);
    if (result.outcome == ProfileDeleteOutcome.deleted && _ref.mounted) {
      unawaited(
        _ref
            .read(eventTrackerProvider)
            .track(
              ServersProfileDeletedEvent(
                servers: switch (servers) {
                  MoveServersTo() => ProfileDeleteServersParam.moved,
                  DeleteServers() => ProfileDeleteServersParam.deleted,
                },
              ),
            ),
      );
    }
    if (result.outcome != ProfileDeleteOutcome.deleted || !result.wasActive) {
      return result.outcome;
    }
    if (!_ref.mounted) return result.outcome;
    _handOver(profiles: remembered.length - 1);
    return result.outcome;
  }

  /// What follows a change of the active profile, after storage is written.
  void _handOver({required int profiles}) {
    // Do not wait for the database stream to notice: the old clients close now.
    for (final kind in ServiceKind.values) {
      _ref.invalidate(activeConnectionProvider(kind));
    }
    final cache = _ref.read(profileImageCacheProvider);
    cache
      ..clear()
      ..clearLiveImages();
    _ref.read(profileEpochProvider.notifier).bump();
    _ref.read(profileNavigatorProvider).goToRoot();
    logProfileSwitch(_ref.read(loggerProvider), profiles: profiles);
  }
}
