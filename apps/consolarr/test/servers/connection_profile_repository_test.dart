// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/data/drift_connection_profile_repository.dart';
import 'package:consolarr/features/servers/data/drift_server_repository.dart';
import 'package:consolarr/features/servers/data/profile_state_keys.dart';
import 'package:consolarr/features/servers/data/server_secret_keys.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/src/cache/payload_cache.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:consolarr/src/database/server_scoped_state.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:security/security.dart';

void main() {
  late AppDatabase db;
  late _RecordingSecretStore secrets;
  late DriftPayloadCache cache;
  late DriftServerRepository servers;
  late DriftConnectionProfileRepository profiles;

  setUp(() {
    db = AppDatabase.memory();
    secrets = _RecordingSecretStore();
    cache = DriftPayloadCache(db);
    servers = DriftServerRepository(db: db, secrets: secrets, cache: cache);
    profiles = DriftConnectionProfileRepository(db: db, servers: servers);
  });
  tearDown(() => db.close());

  ServerDraft draft(
    String host, {
    ServiceKind kind = ServiceKind.sonarr,
    String? id,
  }) => ServerDraft(
    id: id,
    name: 'Server $host',
    kind: kind,
    address: 'https://$host.example',
    pathPrefix: '',
    authMode: AuthMode.apiKey,
    allowCleartext: false,
    credentials: ServerCredentials(
      apiKey: List.filled(12, host.codeUnitAt(0).toString()).join('-'),
    ),
  );

  Future<String> addServer(
    String host, {
    ServiceKind kind = ServiceKind.sonarr,
  }) async =>
      (await servers.save(draft(host, kind: kind))).valueOrNull!.profile.id;

  Future<String> newProfile([String name = 'Work']) async =>
      (await profiles.create(name)).valueOrNull!.id;

  /// Everything one server leaves behind outside the server row.
  Future<void> seedTraces(String id, String host) async {
    await cache.write(id, 'sonarr.series', '[]', DateTime.utc(2026));
    final pin = PinKey(profileId: id, host: '$host.example', port: 443);
    await secrets.write(pin.storageKey, 'pin-$host');
    await db
        .into(db.pinnedMarkerRows)
        .insert(PinnedMarkerRowsCompanion.insert(pinKey: pin.storageKey));
    await db
        .into(db.appStateRows)
        .insert(
          AppStateRowsCompanion.insert(
            key: delugeHostStateKey(id),
            value: 'host-$host',
          ),
        );
  }

  Future<Map<String, Object?>> traces(String id, String host) async {
    final pinKey = PinKey(
      profileId: id,
      host: '$host.example',
      port: 443,
    ).storageKey;
    final state = {
      for (final r in await db.select(db.appStateRows).get()) r.key: r.value,
    };
    return {
      'apiKey': await secrets.peek(ServerSecretKeys.apiKey(id)) != null,
      'pin': await secrets.peek(pinKey) != null,
      'marker': (await db.select(db.pinnedMarkerRows).get()).any(
        (r) => r.pinKey == pinKey,
      ),
      'cache': await cache.read(id, 'sonarr.series') != null,
      'state': state.containsKey(delugeHostStateKey(id)),
      'revision': state.containsKey(DriftServerRepository.revisionKey(id)),
      'row': await servers.find(id) != null,
    };
  }

  const gone = {
    'apiKey': false,
    'pin': false,
    'marker': false,
    'cache': false,
    'state': false,
    'revision': false,
    'row': false,
  };
  const kept = {
    'apiKey': true,
    'pin': true,
    'marker': true,
    'cache': true,
    'state': true,
    'revision': true,
    'row': true,
  };

  group('names', () {
    test('invisible and bidirectional characters are refused', () {
      final codes = [
        0x061c,
        0x180e,
        0x200b,
        0x200c,
        0x200d,
        0x2060,
        0x2061,
        0x2062,
        0x2063,
        0x2064,
        0xfeff,
      ];
      for (final code in codes) {
        final c = String.fromCharCode(code);
        expect(
          checkProfileName('a${c}b').problem,
          ProfileNameProblem.controlCharacter,
          reason: code.toRadixString(16),
        );
        // A name of nothing visible is never accepted, in any combination.
        expect(
          checkProfileName(c).name,
          isNull,
          reason: code.toRadixString(16),
        );
        expect(checkProfileName(' $c$c ').name, isNull);
      }
      expect(
        checkProfileName(codes.map(String.fromCharCode).join()).name,
        isNull,
      );
    });

    test('are trimmed, 1 to 40 characters, with no control characters', () {
      expect(checkProfileName('  Home  ').name, 'Home');
      expect(checkProfileName('').problem, ProfileNameProblem.empty);
      expect(checkProfileName(' \t ').problem, ProfileNameProblem.empty);
      expect(checkProfileName('a' * 40).name, 'a' * 40);
      expect(checkProfileName('a' * 41).problem, ProfileNameProblem.tooLong);
      // Characters, not UTF-16 units.
      expect(checkProfileName('\u{1F3E0}' * 40).name, isNotNull);
      expect(checkProfileName('\u{1F3E0}' * 41).problem, isNotNull);
      for (final code in [
        0x0,
        0x0a,
        0x7f,
        0x85,
        0x2028,
        0x202e,
        0x2066,
        0x200f,
      ]) {
        final bad = 'a${String.fromCharCode(code)}b';
        expect(
          checkProfileName(bad).problem,
          ProfileNameProblem.controlCharacter,
          reason: code.toRadixString(16),
        );
      }
      // Ordinary text in other scripts is fine.
      expect(checkProfileName('منزل').name, isNotNull);
    });

    test(
      'create and rename store the trimmed name; duplicates are fine',
      () async {
        final a = (await profiles.create('  Home ')).valueOrNull!;
        final b = (await profiles.create('Home')).valueOrNull!;
        expect(a.name, 'Home');
        expect(a.id, isNot(b.id));
        expect(a.id, matches(RegExp(r'^[0-9a-f]{32}$')));
        final renamed = (await profiles.rename(a.id, ' Away ')).valueOrNull!;
        expect(renamed.name, 'Away');
        expect((await profiles.watchAll().first).map((p) => p.name), [
          '',
          'Away',
          'Home',
        ]);
      },
    );

    test('a refused name is a parse error and stores nothing', () async {
      for (final bad in ['', '   ', 'a' * 41, 'a\nb']) {
        final r = await profiles.create(bad);
        expect(r.errorOrNull?.category, ErrorCategory.parseError);
      }
      final id = await newProfile();
      final r = await profiles.rename(id, '');
      expect(r.errorOrNull?.category, ErrorCategory.parseError);
      expect(await profiles.watchAll().first, hasLength(2));
      expect((await profiles.watchAll().first).last.name, 'Work');
    });

    test('renaming an unknown profile is not found', () async {
      final r = await profiles.rename('nope', 'X');
      expect(r.errorOrNull?.category, ErrorCategory.notFound);
    });

    test('the profile type never prints its name', () {
      const p = ConnectionProfile(id: 'p1', name: 'Secret place', sortOrder: 1);
      expect(p.toString(), isNot(contains('Secret')));
    });
  });

  group('active profile', () {
    test(
      'a fresh database has the unnamed default, and it is active',
      () async {
        final all = await profiles.watchAll().first;
        expect(all.single.id, defaultProfileId);
        expect(all.single.name, isEmpty);
        expect((await profiles.watchActive().first).id, defaultProfileId);
      },
    );

    test('a missing or dangling profiles.active falls back to the first '
        'profile, never to every server', () async {
      final work = await newProfile();
      final home = await addServer('home');
      await profiles.moveServer(home, work);
      await addServer('lab'); // joins the active (default) profile
      // Missing key.
      expect((await profiles.watchActive().first).id, defaultProfileId);
      expect(
        (await servers.watchAll().first).map((e) => e.profile.address.host),
        ['lab.example'],
      );
      // Dangling key.
      await db
          .into(db.appStateRows)
          .insert(
            AppStateRowsCompanion.insert(
              key: ProfileStateKeys.active,
              value: 'deleted-profile',
            ),
          );
      expect((await profiles.watchActive().first).id, defaultProfileId);
      expect(
        (await servers.watchAll().first).map((e) => e.profile.address.host),
        ['lab.example'],
      );
      // The first profile by order is the fallback, whatever its id.
      await profiles.reorder([work, defaultProfileId]);
      expect((await profiles.watchActive().first).id, work);
      expect(
        (await servers.watchAll().first).map((e) => e.profile.address.host),
        ['home.example'],
      );
    });

    test('setActive switches watchAll and ignores unknown ids', () async {
      final work = await newProfile();
      await addServer('home');
      final seen = <List<String>>[];
      final sub = servers.watchAll().listen(
        (l) => seen.add([for (final e in l) e.profile.address.host]),
      );
      addTearDown(sub.cancel);
      await pumpEventQueue();
      await profiles.setActive('nope');
      expect((await profiles.watchActive().first).id, defaultProfileId);
      await profiles.setActive(work);
      await pumpEventQueue();
      expect((await profiles.watchActive().first).id, work);
      expect(seen.first, ['home.example']);
      expect(seen.last, isEmpty);
    });

    test('new servers join the active profile', () async {
      final work = await newProfile();
      await profiles.setActive(work);
      final id = await addServer('lab');
      expect((await servers.find(id))!.connectionProfileId, work);
      await profiles.setActive(defaultProfileId);
      expect(await servers.watchAll().first, isEmpty);
    });

    test(
      'editing a server keeps its profile, even when another is active',
      () async {
        final work = await newProfile();
        final id = await addServer('lab');
        await profiles.moveServer(id, work);
        await profiles.setActive(defaultProfileId);
        await servers.save(draft('lab', id: id));
        expect((await servers.find(id))!.connectionProfileId, work);
      },
    );
  });

  group('scoping', () {
    test(
      'activeId, setActive and setStartup act on the active profile',
      () async {
        final work = await newProfile();
        final a = await addServer('a');
        final b = await addServer('b');
        await servers.setActive(ServiceKind.sonarr, b);
        await servers.setStartup(b);
        await profiles.moveServer(a, work);

        await profiles.setActive(work);
        expect(await servers.activeId(ServiceKind.sonarr), a);
        await servers.setStartup(a);
        await profiles.setActive(defaultProfileId);
        // Each profile has its own active server and its own startup server.
        expect(await servers.activeId(ServiceKind.sonarr), b);
        expect((await servers.watchAll().first).single.isStartup, isTrue);
        expect((await servers.find(a))!.isStartup, isTrue);

        // A server of another profile is neither made active nor startup here.
        await servers.setStartup(a);
        expect((await servers.find(b))!.isStartup, isFalse);
        expect((await servers.find(a))!.isStartup, isTrue);
        await servers.setStartup(null);
        expect((await servers.find(b))!.isStartup, isFalse);
        expect((await servers.find(a))!.isStartup, isTrue);
      },
    );

    test('reorder only renumbers the active profile', () async {
      final work = await newProfile();
      final a = await addServer('a');
      final b = await addServer('b');
      final c = await addServer('c');
      await profiles.moveServer(c, work);
      final cOrder = (await servers.find(c))!.sortOrder;
      await servers.reorder([b, a, c]);
      expect((await servers.watchAll().first).map((e) => e.profile.id), [b, a]);
      expect((await servers.find(c))!.sortOrder, cOrder);
    });

    test('watchConnectionKey follows the active profile', () async {
      final work = await newProfile();
      final a = await addServer('a');
      final b = await addServer('b');
      await profiles.moveServer(b, work);
      final keys = <String?>[];
      final sub = servers
          .watchConnectionKey(ServiceKind.sonarr)
          .listen((k) => keys.add(k.serverId));
      addTearDown(sub.cancel);
      await pumpEventQueue();
      await profiles.setActive(work);
      await pumpEventQueue();
      await profiles.setActive(defaultProfileId);
      await pumpEventQueue();
      expect(keys, [a, b, a]);
    });

    test('with one profile watchAll equals watchEverything', () async {
      await addServer('a');
      await addServer('b', kind: ServiceKind.radarr);
      await addServer('c', kind: ServiceKind.qbittorrent);
      final ids = (await servers.watchAll().first).map((e) => e.profile.id);
      final every = (await servers.watchEverything().first).map(
        (e) => e.profile.id,
      );
      expect(ids, every);
      expect(ids, hasLength(3));
    });

    test('watchEverything spans every profile', () async {
      final work = await newProfile();
      final a = await addServer('a');
      final b = await addServer('b');
      await profiles.moveServer(b, work);
      expect((await servers.watchAll().first).map((e) => e.profile.id), [a]);
      expect((await servers.watchEverything().first).map((e) => e.profile.id), [
        a,
        b,
      ]);
    });

    test('unrelated app-state writes do not re-read the servers', () async {
      await addServer('a');
      var emissions = 0;
      final sub = servers.watchAll().listen((_) => emissions++);
      addTearDown(sub.cancel);
      await pumpEventQueue();
      final before = emissions;
      await db
          .into(db.appStateRows)
          .insert(AppStateRowsCompanion.insert(key: 'pref', value: '1'));
      await pumpEventQueue();
      expect(emissions, before);
    });

    test(
      'deleting a server clears it as the active server of any profile',
      () async {
        final work = await newProfile();
        final a = await addServer('a');
        await servers.setActive(ServiceKind.sonarr, a);
        await profiles.moveServer(a, work);
        await profiles.setActive(work);
        await servers.setActive(ServiceKind.sonarr, a);
        await servers.delete(a);
        final keys = (await db.select(db.appStateRows).get()).map((r) => r.key);
        expect(keys.where((k) => k.contains('.active.')), isEmpty);
      },
    );
  });

  group('startup mode', () {
    test('defaults to the last used profile and round-trips', () async {
      final work = await newProfile();
      expect(await profiles.watchStartupMode().first, const LastUsedProfile());
      await profiles.setStartupMode(FixedProfile(work));
      expect(await profiles.watchStartupMode().first, FixedProfile(work));
      await profiles.setStartupMode(const LastUsedProfile());
      expect(await profiles.watchStartupMode().first, const LastUsedProfile());
    });

    test('a fixed profile that does not exist reads as last used', () async {
      await profiles.setStartupMode(const FixedProfile('gone'));
      expect(await profiles.watchStartupMode().first, const LastUsedProfile());
    });
  });

  group('reorder', () {
    test('persists the order and keeps unlisted profiles after', () async {
      final a = await newProfile('A');
      final b = await newProfile('B');
      await profiles.reorder([b, a]);
      expect((await profiles.watchAll().first).map((p) => p.id), [
        b,
        a,
        defaultProfileId,
      ]);
      await profiles.reorder([a, 'nope']);
      expect((await profiles.watchAll().first).map((p) => p.id), [
        a,
        b,
        defaultProfileId,
      ]);
    });
  });

  group('moveServer', () {
    test(
      'keeps the id, so pins and secrets follow, and touches no secret',
      () async {
        final work = await newProfile();
        final id = await addServer('a');
        await seedTraces(id, 'a');
        await servers.setActive(ServiceKind.sonarr, id);
        await servers.setStartup(id);
        secrets.calls.clear();

        await profiles.moveServer(id, work);

        expect(secrets.calls, isEmpty);
        final entry = (await servers.find(id))!;
        expect(entry.connectionProfileId, work);
        expect(entry.isStartup, isFalse);
        expect(await traces(id, 'a'), kept);
        // It no longer is the default profile's active server.
        expect(await servers.activeId(ServiceKind.sonarr), isNull);
        expect(await servers.watchAll().first, isEmpty);
      },
    );

    test(
      'goes last in the new profile and is never its startup server',
      () async {
        final work = await newProfile();
        final a = await addServer('a');
        await addServer('b');
        await profiles.setActive(work);
        final c = await addServer('c');
        await servers.setStartup(c);
        await profiles.setActive(defaultProfileId);
        await servers.setStartup(a);
        await profiles.moveServer(a, work);
        await profiles.setActive(work);
        final list = await servers.watchAll().first;
        expect(list.map((e) => e.profile.id), [c, a]);
        expect(list.where((e) => e.isStartup).map((e) => e.profile.id), [c]);
      },
    );

    test('an unknown server or profile does nothing', () async {
      final id = await addServer('a');
      await profiles.moveServer(id, 'nope');
      await profiles.moveServer('nope', defaultProfileId);
      expect((await servers.find(id))!.connectionProfileId, defaultProfileId);
    });
  });

  group('delete', () {
    test('the last profile cannot be deleted', () async {
      final id = await addServer('a');
      expect(
        await profiles.delete(defaultProfileId, const DeleteServers()),
        ProfileDeleteOutcome.lastProfile,
      );
      expect(
        await profiles.delete(
          defaultProfileId,
          const MoveServersTo(defaultProfileId),
        ),
        ProfileDeleteOutcome.lastProfile,
      );
      expect(await servers.find(id), isNotNull);
      expect(await profiles.watchAll().first, hasLength(1));
    });

    test('unknown profiles and bad targets are refused', () async {
      final work = await newProfile();
      expect(
        await profiles.delete('nope', const DeleteServers()),
        ProfileDeleteOutcome.unknownProfile,
      );
      expect(
        await profiles.delete(work, MoveServersTo(work)),
        ProfileDeleteOutcome.invalidTarget,
      );
      expect(
        await profiles.delete(work, const MoveServersTo('nope')),
        ProfileDeleteOutcome.invalidTarget,
      );
      expect(await profiles.watchAll().first, hasLength(2));
    });

    test('deleting its servers removes exactly their secrets, pins, markers, '
        'cache and state, and nothing of other profiles', () async {
      final work = await newProfile();
      final keepId = await addServer('keep');
      final goneA = await addServer('gone-a');
      final goneB = await addServer('gone-b', kind: ServiceKind.radarr);
      for (final (id, host) in [
        (keepId, 'keep'),
        (goneA, 'gone-a'),
        (goneB, 'gone-b'),
      ]) {
        await seedTraces(id, host);
      }
      await profiles.moveServer(goneA, work);
      await profiles.moveServer(goneB, work);
      await profiles.setActive(work);
      await servers.setActive(ServiceKind.sonarr, goneA);
      await profiles.setStartupMode(FixedProfile(work));
      await db
          .into(db.appStateRows)
          .insert(
            AppStateRowsCompanion.insert(
              key: ProfileStateKeys.selectedKind(work, 'torrents'),
              value: 'deluge',
            ),
          );

      expect(
        await profiles.delete(work, const DeleteServers()),
        ProfileDeleteOutcome.deleted,
      );

      expect(await traces(goneA, 'gone-a'), gone);
      expect(await traces(goneB, 'gone-b'), gone);
      expect(await traces(keepId, 'keep'), kept);
      expect(await secrets.peek(ServerSecretKeys.apiKey(keepId)), isNotNull);
      // The profile and everything keyed by it is gone.
      expect((await profiles.watchAll().first).map((p) => p.id), [
        defaultProfileId,
      ]);
      final keys = (await db.select(db.appStateRows).get()).map((r) => r.key);
      expect(keys.where((k) => k.contains(work)), isEmpty);
      // The active profile and the startup mode fall back.
      expect((await profiles.watchActive().first).id, defaultProfileId);
      expect(await profiles.watchStartupMode().first, const LastUsedProfile());
      expect((await servers.watchAll().first).single.profile.id, keepId);
    });

    test(
      'moving its servers keeps ids, secrets, pins, markers and cache',
      () async {
        final work = await newProfile();
        final a = await addServer('a');
        final b = await addServer('b', kind: ServiceKind.radarr);
        final other = await addServer('other');
        for (final (id, host) in [(a, 'a'), (b, 'b'), (other, 'other')]) {
          await seedTraces(id, host);
        }
        await profiles.moveServer(a, work);
        await profiles.moveServer(b, work);
        await profiles.setActive(work);
        await servers.setActive(ServiceKind.sonarr, a);
        secrets.calls.clear();
        final secretsBefore = secrets.snapshot();
        final markersBefore = (await db.select(db.pinnedMarkerRows).get())
            .map((r) => r.pinKey)
            .toSet();

        expect(
          await profiles.delete(work, const MoveServersTo(defaultProfileId)),
          ProfileDeleteOutcome.deleted,
        );

        // Not one secret was read, written or deleted.
        expect(secrets.calls, isEmpty);
        expect(secrets.snapshot(), secretsBefore);
        expect(
          (await db.select(db.pinnedMarkerRows).get())
              .map((r) => r.pinKey)
              .toSet(),
          markersBefore,
        );
        for (final (id, host) in [(a, 'a'), (b, 'b'), (other, 'other')]) {
          expect(await traces(id, host), kept);
          expect(
            (await servers.find(id))!.connectionProfileId,
            defaultProfileId,
          );
        }
        expect((await profiles.watchAll().first).map((p) => p.id), [
          defaultProfileId,
        ]);
        // The moved servers are in the target profile, which is now active.
        expect((await profiles.watchActive().first).id, defaultProfileId);
        expect((await servers.watchAll().first).map((e) => e.profile.id), [
          other,
          a,
          b,
        ]);
        // The deleted profile's active choices went with it.
        final keys = (await db.select(db.appStateRows).get()).map((r) => r.key);
        expect(keys.where((k) => k.contains(work)), isEmpty);
      },
    );

    test(
      'deleting the active profile while moving makes the target active',
      () async {
        final work = await newProfile('Work');
        final home = await newProfile('Home');
        final id = await addServer('a');
        await profiles.moveServer(id, work);
        await profiles.setActive(work);
        await profiles.delete(work, MoveServersTo(home));
        expect((await profiles.watchActive().first).id, home);
        expect((await servers.watchAll().first).single.profile.id, id);
      },
    );

    test('deleting an inactive profile leaves the active one', () async {
      final work = await newProfile();
      await profiles.delete(work, const DeleteServers());
      expect((await profiles.watchActive().first).id, defaultProfileId);
    });
  });
}

/// A secret store that records every call, so a test can prove there were
/// none, and can be looked into without recording.
class _RecordingSecretStore extends InMemorySecretStore {
  final calls = <String>[];
  final _mirror = <String, String>{};

  Map<String, String> snapshot() => {..._mirror};

  /// Reads a value without recording the call.
  Future<String?> peek(String key) async => _mirror[key];

  @override
  Future<String?> read(String key) {
    calls.add('read');
    return super.read(key);
  }

  @override
  Future<void> write(String key, String value) {
    calls.add('write');
    _mirror[key] = value;
    return super.write(key, value);
  }

  @override
  Future<void> delete(String key) {
    calls.add('delete');
    _mirror.remove(key);
    return super.delete(key);
  }

  @override
  Future<void> deleteAll() {
    calls.add('deleteAll');
    _mirror.clear();
    return super.deleteAll();
  }
}
