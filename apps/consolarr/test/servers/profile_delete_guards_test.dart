// SPDX-License-Identifier: GPL-3.0-or-later

// `ProfileSwitcher.deleteProfile` guards from the B2 security review: it
// refuses while the app is locked (like `switchTo`), checks `ref.mounted`
// around its awaits, and learns "was the active profile" from the same atomic
// operation that deletes (never from an earlier read).

import 'dart:async';

import 'package:consolarr/features/servers/application/profile_switcher.dart';
import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/data/drift_connection_profile_repository.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/domain/connection_profile_repository.dart';
import 'package:consolarr/features/settings/application/lock_controller.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:consolarr/src/providers.dart';
import 'package:core/core.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:security/security.dart';

class _Navigator implements ProfileNavigator {
  int roots = 0;
  @override
  void goToRoot() => roots++;
}

class _Locked extends Notifier<bool> {
  @override
  bool build() => false;
  void lock({required bool on}) => state = on;
}

final _lockedFlag = NotifierProvider<_Locked, bool>(_Locked.new);

/// The real repository with seams: a stale "active" read, a hook that runs
/// right before a delete (a switch landing at the worst moment) and a hook on
/// the list read the switcher makes.
class _Repo implements ConnectionProfileRepository {
  _Repo(this.inner);

  final ConnectionProfileRepository inner;
  ConnectionProfile? staleActive;
  Future<void> Function()? beforeDelete;
  void Function()? onLoadAll;
  int deletes = 0;

  @override
  Stream<List<ConnectionProfile>> watchAll() => inner.watchAll();

  @override
  Future<List<ConnectionProfile>> loadAll() {
    onLoadAll?.call();
    return inner.loadAll();
  }

  @override
  Stream<ConnectionProfile> watchActive() => inner.watchActive();

  @override
  Future<ConnectionProfile> loadActive() async =>
      staleActive ?? await inner.loadActive();

  @override
  Future<Map<String, int>> loadServerCounts() => inner.loadServerCounts();

  @override
  Future<ProfileDeleteOutcome> delete(
    String id,
    ProfileDeletion servers,
  ) async => (await deleteWithResult(id, servers)).outcome;

  @override
  Future<ProfileDeleteResult> deleteWithResult(
    String id,
    ProfileDeletion servers,
  ) async {
    deletes++;
    await beforeDelete?.call();
    return inner.deleteWithResult(id, servers);
  }

  @override
  Stream<Map<String, int>> watchServerCounts() => inner.watchServerCounts();
  @override
  Future<Result<ConnectionProfile>> create(String name) => inner.create(name);
  @override
  Future<Result<ConnectionProfile>> rename(String id, String name) =>
      inner.rename(id, name);
  @override
  Future<void> reorder(List<String> idsInOrder) => inner.reorder(idsInOrder);
  @override
  Future<void> setActive(String id) => inner.setActive(id);
  @override
  Stream<ProfileStartupMode> watchStartupMode() => inner.watchStartupMode();
  @override
  Future<void> setStartupMode(ProfileStartupMode mode) =>
      inner.setStartupMode(mode);
  @override
  Future<void> moveServer(String serverId, String profileId) =>
      inner.moveServer(serverId, profileId);
}

void main() {
  late AppDatabase db;
  late _Navigator navigator;
  late ProviderContainer c;
  late _Repo repo;
  late ImageCache images;

  setUp(() {
    db = AppDatabase.memory();
    navigator = _Navigator();
    images = ImageCache();
    c = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        databaseProvider.overrideWithValue(db),
        secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        pinStoreProvider.overrideWithValue(InMemoryPinStore()),
        profileNavigatorProvider.overrideWithValue(navigator),
        profileImageCacheProvider.overrideWithValue(images),
        appLockedProvider.overrideWith((ref) => ref.watch(_lockedFlag)),
        connectionProfileRepositoryProvider.overrideWith(
          (ref) => repo = _Repo(
            DriftConnectionProfileRepository(
              db: ref.watch(databaseProvider),
              servers: ref.watch(serverRepositoryProvider),
            ),
          ),
        ),
      ],
    );
  });
  tearDown(() async {
    c.dispose();
    await db.close();
  });

  /// Home (the built-in profile) is active; [work] is a second profile.
  Future<String> twoProfiles() async {
    final profiles = c.read(connectionProfileRepositoryProvider);
    return (await profiles.create('Work')).valueOrNull!.id;
  }

  Future<List<String>> ids() async => [
    for (final p
        in await c.read(connectionProfileRepositoryProvider).watchAll().first)
      p.id,
  ];

  group('deleteProfile while the app is locked', () {
    test('is refused: nothing is deleted or handed over; works after the '
        'unlock', () async {
      final work = await twoProfiles();
      final switcher = c.read(profileSwitcherProvider);
      c.read(_lockedFlag.notifier).lock(on: true);

      expect(
        await switcher.deleteProfile(work, const DeleteServers()),
        ProfileDeleteOutcome.locked,
      );
      expect(repo.deletes, 0, reason: 'the repository was never asked');
      expect(await ids(), contains(work));
      expect(navigator.roots, 0);
      expect(c.read(profileEpochProvider), 0);

      c.read(_lockedFlag.notifier).lock(on: false);
      expect(
        await switcher.deleteProfile(work, const DeleteServers()),
        ProfileDeleteOutcome.deleted,
      );
      expect(await ids(), isNot(contains(work)));
    });

    test(
      'a lock that engages while the delete is queued still refuses',
      () async {
        final work = await twoProfiles();
        final switcher = c.read(profileSwitcherProvider);
        final pending = switcher.deleteProfile(work, const DeleteServers());
        c.read(_lockedFlag.notifier).lock(on: true);
        expect(await pending, ProfileDeleteOutcome.locked);
        expect(repo.deletes, 0);
        expect(await ids(), contains(work));
      },
    );

    test('a lock that engages during the async reads still refuses, before '
        'the repository deletes anything', () async {
      final work = await twoProfiles();
      repo.onLoadAll = () => c.read(_lockedFlag.notifier).lock(on: true);
      expect(
        await c
            .read(profileSwitcherProvider)
            .deleteProfile(work, const DeleteServers()),
        ProfileDeleteOutcome.locked,
      );
      expect(repo.deletes, 0);
      expect(await ids(), contains(work));
    });
  });

  group('deleteProfile and the provider lifetime', () {
    test('a disposed container is refused before the first read', () async {
      final work = await twoProfiles();
      final switcher = c.read(profileSwitcherProvider);
      c.dispose();
      expect(
        await switcher.deleteProfile(work, const DeleteServers()),
        ProfileDeleteOutcome.cancelled,
      );
      expect(repo.deletes, 0);
    });

    test('a container disposed during the list read hands nothing over and '
        'deletes nothing', () async {
      final work = await twoProfiles();
      repo.onLoadAll = () => scheduleMicrotask(c.dispose);
      expect(
        await c
            .read(profileSwitcherProvider)
            .deleteProfile(work, const DeleteServers()),
        ProfileDeleteOutcome.cancelled,
      );
      expect(repo.deletes, 0);
      expect(navigator.roots, 0);
    });
  });

  group(
    '"was it the active profile" is decided atomically with the delete',
    () {
      test('a switch that lands between an earlier read and the delete does '
          'not look like deleting the active profile', () async {
        final work = await twoProfiles();
        final inner = c.read(connectionProfileRepositoryProvider) as _Repo;
        // The switcher is told "home is active"; by the time the delete runs a
        // switch to work has landed, so home is no longer the active profile.
        inner.staleActive = const ConnectionProfile(
          id: defaultProfileId,
          name: '',
          sortOrder: 0,
        );
        inner.beforeDelete = () => inner.inner.setActive(work);

        final outcome = await c
            .read(profileSwitcherProvider)
            .deleteProfile(defaultProfileId, MoveServersTo(work));

        expect(outcome, ProfileDeleteOutcome.deleted);
        expect(navigator.roots, 0, reason: 'work was already active');
        expect(c.read(profileEpochProvider), 0);
      });

      test('a delete of the profile that is active at that moment hands over '
          'even when an earlier read said otherwise', () async {
        final work = await twoProfiles();
        final inner = c.read(connectionProfileRepositoryProvider) as _Repo;
        inner.staleActive = ConnectionProfile(
          id: work,
          name: 'Work',
          sortOrder: 1,
        );
        // Home is the stored active profile and it is the one being deleted.
        final outcome = await c
            .read(profileSwitcherProvider)
            .deleteProfile(defaultProfileId, MoveServersTo(work));

        expect(outcome, ProfileDeleteOutcome.deleted);
        expect(navigator.roots, 1);
        expect(c.read(profileEpochProvider), 1);
      });

      test(
        'the repository reports it from inside its own transaction',
        () async {
          final work = await twoProfiles();
          final real =
              (c.read(connectionProfileRepositoryProvider) as _Repo).inner;
          final result = await real.deleteWithResult(
            defaultProfileId,
            MoveServersTo(work),
          );
          expect(result.outcome, ProfileDeleteOutcome.deleted);
          expect(result.wasActive, isTrue);

          final again = await real.deleteWithResult(
            work,
            const DeleteServers(),
          );
          expect(again.outcome, ProfileDeleteOutcome.lastProfile);
          expect(
            again.wasActive,
            isFalse,
            reason: 'refused: nothing was active',
          );
        },
      );

      test(
        'a concurrent setActive and delete agree with the stored state',
        () async {
          final work = await twoProfiles();
          final real =
              (c.read(connectionProfileRepositoryProvider) as _Repo).inner;
          final results = await Future.wait<Object?>([
            real.setActive(work),
            real.deleteWithResult(work, MoveServersTo(defaultProfileId)),
          ]);
          final result = results[1]! as ProfileDeleteResult;
          expect(result.outcome, ProfileDeleteOutcome.deleted);
          // Whatever order they ran in, the active profile exists and the flag
          // says whether work was active when it was deleted.
          expect((await real.watchActive().first).id, defaultProfileId);
          if (result.wasActive) {
            expect(await ids(), [defaultProfileId]);
          }
        },
      );
    },
  );
}
