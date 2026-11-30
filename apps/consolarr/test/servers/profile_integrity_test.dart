// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:consolarr/features/servers/data/drift_connection_profile_repository.dart';
import 'package:consolarr/features/servers/data/drift_server_repository.dart';
import 'package:consolarr/features/servers/data/profile_state_keys.dart';
import 'package:consolarr/features/servers/data/profiles_migration.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/src/cache/payload_cache.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:core/core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:security/security.dart';

void main() {
  late AppDatabase db;
  late DriftServerRepository servers;
  late DriftConnectionProfileRepository profiles;

  ServerDraft draft(String host) => ServerDraft(
    name: 'Server $host',
    kind: ServiceKind.sonarr,
    address: 'https://$host.example',
    pathPrefix: '',
    authMode: AuthMode.apiKey,
    allowCleartext: false,
    credentials: ServerCredentials(apiKey: 'key_for_$host'),
  );

  void open(AppDatabase database) {
    db = database;
    servers = DriftServerRepository(
      db: db,
      secrets: InMemorySecretStore(),
      cache: DriftPayloadCache(db),
    );
    profiles = DriftConnectionProfileRepository(db: db, servers: servers);
  }

  setUp(() => open(AppDatabase.memory()));
  tearDown(() => db.close());

  Future<Set<String>> profileIds() async => {
    for (final r in await db.select(db.connectionProfileRows).get()) r.id,
  };

  Future<List<String>> orphans() async {
    final ids = await profileIds();
    return [
      for (final r in await db.select(db.serverRows).get())
        if (!ids.contains(r.connectionProfileId)) r.id,
    ];
  }

  group('concurrent deletes', () {
    for (final deleteServers in [false, true]) {
      test('default and Work deleted at once: exactly one wins, one profile '
          'remains, no server is orphaned '
          '(${deleteServers ? 'delete servers' : 'move servers'})', () async {
        await servers.save(draft('a'));
        final work = (await profiles.create('Work')).valueOrNull!.id;
        await profiles.setActive(work);
        await servers.save(draft('b'));
        final results = await Future.wait([
          profiles.delete(
            defaultProfileId,
            deleteServers ? const DeleteServers() : MoveServersTo(work),
          ),
          profiles.delete(
            work,
            deleteServers
                ? const DeleteServers()
                : const MoveServersTo(defaultProfileId),
          ),
        ]);
        expect(
          results.where((r) => r == ProfileDeleteOutcome.deleted),
          hasLength(1),
          reason: '$results',
        );
        expect(await profileIds(), hasLength(1));
        expect(await orphans(), isEmpty);
        // The active profile resolves to the survivor.
        final active = await profiles.watchActive().first;
        expect(await profileIds(), {active.id});
      });
    }
  });

  group('self-heal', () {
    test('an empty profiles table gets the default profile back', () async {
      await db.delete(db.connectionProfileRows).go();
      await healProfiles(db);
      expect(await profileIds(), {defaultProfileId});
    });

    test('servers with an unknown profile id join the first profile', () async {
      final work = (await profiles.create('Work')).valueOrNull!.id;
      await servers.save(draft('a'));
      await db.customStatement(
        "UPDATE server_rows SET connection_profile_id = 'vanished'",
      );
      await healProfiles(db);
      final rows = await db.select(db.serverRows).get();
      expect(rows.single.connectionProfileId, defaultProfileId);
      expect(work, isNot(defaultProfileId));
      expect(await orphans(), isEmpty);
    });

    test('with no profile at all, servers are re-homed to the recreated '
        'default', () async {
      await servers.save(draft('a'));
      await db.customStatement(
        "UPDATE server_rows SET connection_profile_id = 'vanished'",
      );
      await db.delete(db.connectionProfileRows).go();
      await healProfiles(db);
      expect(await orphans(), isEmpty);
      expect(await profileIds(), {defaultProfileId});
    });

    test('healing a healthy database changes nothing', () async {
      await servers.save(draft('a'));
      final before = await db.select(db.serverRows).get();
      await healProfiles(db);
      expect(await db.select(db.serverRows).get(), before);
    });

    test('it runs when the database is opened', () async {
      final dir = await Directory.systemTemp.createTemp('consolarr_heal');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/db.sqlite');
      await db.close();
      open(AppDatabase(NativeDatabase(file)));
      await servers.save(draft('a'));
      await db.customStatement(
        "UPDATE server_rows SET connection_profile_id = 'vanished'",
      );
      await db.delete(db.connectionProfileRows).go();
      await db.close();

      open(AppDatabase(NativeDatabase(file)));
      expect(await profileIds(), {defaultProfileId});
      expect(await orphans(), isEmpty);
    });
  });

  group('saving a server', () {
    test('a profile deleted while saving never leaves a dangling id', () async {
      final work = (await profiles.create('Work')).valueOrNull!.id;
      await profiles.setActive(work);
      final first = servers.save(draft('a'));
      final deleted = profiles.delete(
        work,
        const MoveServersTo(defaultProfileId),
      );
      final second = servers.save(draft('b'));
      expect((await first).isOk, isTrue);
      expect((await second).isOk, isTrue);
      expect(await deleted, ProfileDeleteOutcome.deleted);
      expect(await orphans(), isEmpty);
      expect(await db.select(db.serverRows).get(), hasLength(2));
    });

    test('the active profile is resolved inside the insert transaction: '
        'a stored active id that is gone falls back to the first '
        'profile', () async {
      await db
          .into(db.appStateRows)
          .insertOnConflictUpdate(
            AppStateRowsCompanion.insert(
              key: ProfileStateKeys.active,
              value: 'vanished',
            ),
          );
      final saved = (await servers.save(draft('a'))).valueOrNull!;
      expect(saved.connectionProfileId, defaultProfileId);
    });
  });

  group('watchAll', () {
    test('an active-profile change right after subscribing still re-emits '
        '(the first active-id value is not dropped blindly)', () async {
      await servers.save(draft('a'));
      final work = (await profiles.create('Work')).valueOrNull!.id;
      await profiles.setActive(work);
      await servers.save(draft('b'));
      await profiles.setActive(defaultProfileId);

      final seen = <List<String>>[];
      final sub = servers.watchAll().listen(
        (list) => seen.add([for (final e in list) e.profile.name]),
      );
      addTearDown(sub.cancel);
      // Before any value has been delivered.
      await profiles.setActive(work);
      await pumpEventQueue();
      expect(seen.last, ['Server b']);
      // And no duplicate of the same list for one change.
      for (var i = 1; i < seen.length; i++) {
        expect(seen[i], isNot(seen[i - 1]));
      }
    });
  });
}
