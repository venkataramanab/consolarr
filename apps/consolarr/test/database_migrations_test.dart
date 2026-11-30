// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:consolarr/features/servers/data/drift_server_repository.dart';
import 'package:consolarr/features/servers/data/profiles_migration.dart';
import 'package:consolarr/src/cache/payload_cache.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:consolarr/src/database/migrations.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:security/security.dart';

/// The skeleton's schema (version 1), as an installed app would have it.
const _v1Schema = [
  '''CREATE TABLE server_rows (
    id TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL,
    address TEXT NOT NULL, alternate_address TEXT NULL,
    path_prefix TEXT NOT NULL DEFAULT '', auth_mode TEXT NOT NULL,
    header_names TEXT NOT NULL DEFAULT '',
    allow_cleartext INTEGER NOT NULL DEFAULT 0 CHECK (allow_cleartext IN (0, 1)),
    sort_order INTEGER NOT NULL DEFAULT 0,
    is_startup INTEGER NOT NULL DEFAULT 0 CHECK (is_startup IN (0, 1)))''',
  '''CREATE TABLE cached_payload_rows (
    server_id TEXT NOT NULL, "key" TEXT NOT NULL, json TEXT NOT NULL,
    fetched_at_ms INTEGER NOT NULL, PRIMARY KEY (server_id, "key"))''',
  '''CREATE TABLE app_state_rows (
    "key" TEXT NOT NULL PRIMARY KEY, value TEXT NOT NULL)''',
  '''INSERT INTO server_rows (id, name, kind, address, auth_mode)
    VALUES ('s1', 'Example', 'sonarr', 'https://sonarr.example', 'apiKey')''',
];

void main() {
  test('every schema version from 2 to the current one has an owner', () {
    expect(baseSchemaVersion, 1);
    for (var v = baseSchemaVersion + 1; v <= currentSchemaVersion; v++) {
      expect(migrationSteps, contains(v), reason: 'version $v has no step');
    }
    expect(AppDatabase.memory().schemaVersion, currentSchemaVersion);
    expect(currentSchemaVersion, greaterThanOrEqualTo(7));
  });

  test(
    'a version 1 database upgrades through every slot and keeps its data',
    () async {
      final db = AppDatabase(
        NativeDatabase.memory(
          setup: (raw) {
            for (final sql in _v1Schema) {
              raw.execute(sql);
            }
            raw.execute('PRAGMA user_version = $baseSchemaVersion');
          },
        ),
      );
      addTearDown(db.close);
      final rows = await db.select(db.serverRows).get();
      expect(rows.single.id, 's1');
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.data['user_version'], currentSchemaVersion);
      // Slot 6: the pinned markers table exists, empty, and is writable.
      expect(await db.select(db.pinnedMarkerRows).get(), isEmpty);
      await db
          .into(db.pinnedMarkerRows)
          .insert(PinnedMarkerRowsCompanion.insert(pinKey: 'k'));
      expect(await db.select(db.pinnedMarkerRows).get(), hasLength(1));
    },
  );

  test('a missing slot fails loudly instead of skipping a version', () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    await expectLater(
      runMigrations(Migrator(db), db, 1, 3, steps: {2: (m, db) async {}}),
      throwsStateError,
    );
  });

  test('slots run in order', () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final ran = <int>[];
    await runMigrations(
      Migrator(db),
      db,
      1,
      4,
      steps: {
        for (final v in [2, 3, 4]) v: (m, db) async => ran.add(v),
      },
    );
    expect(ran, [2, 3, 4]);
  });

  test('an upgrade that fails part-way leaves the schema and data unchanged '
      '(the runner is one transaction)', () async {
    final dir = await Directory.systemTemp.createTemp('consolarr_atomic');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/db.sqlite');
    NativeDatabase seeded() => NativeDatabase(
      file,
      setup: (raw) {
        if (raw.select('PRAGMA user_version').first.values.first != 0) return;
        for (final sql in [..._schemaAt(6), ..._seed(6)]) {
          raw.execute(sql);
        }
        raw.execute('PRAGMA user_version = 6');
      },
    );

    // Slot 7 does all of its work, then something later in the same upgrade
    // fails.
    final failing = _FailingUpgradeDatabase(seeded());
    await expectLater(
      failing.select(failing.serverRows).get(),
      throwsA(anything),
    );
    await failing.close();

    final inspect = _InspectDatabase(seeded());
    addTearDown(inspect.close);
    expect(
      await inspect.customSelect('SELECT id FROM server_rows').get(),
      hasLength(3),
    );
    expect(inspect.versionBefore, 6, reason: 'the version did not move');
    expect(
      await inspect
          .customSelect(
            "SELECT 1 FROM sqlite_master WHERE name = 'connection_profile_rows'",
          )
          .get(),
      isEmpty,
      reason: 'the new table was rolled back',
    );
    final columns = [
      for (final r
          in await inspect
              .customSelect('PRAGMA table_info("server_rows")')
              .get())
        r.read<String>('name'),
    ];
    expect(columns, isNot(contains('connection_profile_id')));
    expect(await _state(inspect), containsPair('active/sonarr', 's1'));
  });

  group('slot 7: connection profiles', () {
    for (var from = baseSchemaVersion; from < currentSchemaVersion; from++) {
      test('from version $from: servers move to default, state is kept, '
          'secrets are untouched', () async {
        final secrets = _RecordingSecretStore();
        final db = _openAt(from);
        addTearDown(db.close);
        // A repository on the same database proves nothing in the migration
        // reaches the secret store through it.
        DriftServerRepository(
          db: db,
          secrets: secrets,
          cache: DriftPayloadCache(db),
        );

        final servers = await db.select(db.serverRows).get();
        expect(servers.map((r) => r.id), ['s1', 's2', 's3']);
        expect(servers.map((r) => r.connectionProfileId).toSet(), {'default'});
        expect(servers.singleWhere((r) => r.isStartup).id, 's2');

        final profiles = await db.select(db.connectionProfileRows).get();
        expect(profiles.single.id, 'default');
        expect(profiles.single.name, isEmpty);

        final state = await _state(db);
        expect(state['profiles.active'], 'default');
        expect(state['profile.default.active.sonarr'], 's1');
        expect(state['profile.default.active.qbittorrent'], 's3');
        expect(state['profile.default.torrents.selected_kind'], 'qbittorrent');
        // Old keys stay through 0.2.x.
        expect(state['active/sonarr'], 's1');
        expect(state['active/qbittorrent'], 's3');
        expect(state['torrents.selected_kind'], 'qbittorrent');
        // Other state is untouched and nothing else was invented.
        expect(state['rev/s1'], '3');
        expect(state['sonarr.view_mode'], 'grid');
        expect(state.keys.where((k) => k.startsWith('profile')).toSet(), {
          'profiles.active',
          'profile.default.active.sonarr',
          'profile.default.active.radarr',
          'profile.default.active.qbittorrent',
          'profile.default.torrents.selected_kind',
          'profile.default.sonarr.selected_kind',
        });

        final cached = await db.select(db.cachedPayloadRows).get();
        expect(cached.single.serverId, 's1');
        if (from >= 6) {
          final markers = await db.select(db.pinnedMarkerRows).get();
          expect(markers.single.pinKey, 's1-pin');
        }
        expect(secrets.calls, isEmpty);
      });

      test('from version $from: running the step again changes nothing, and '
          'the schema equals a fresh install', () async {
        final db = _openAt(from);
        addTearDown(db.close);
        await db.select(db.serverRows).get(); // runs the upgrade
        final before = await _dump(db);

        await profilesMigration(Migrator(db), db);
        await profilesMigration(Migrator(db), db);
        expect(await _dump(db), before);

        final fresh = AppDatabase.memory();
        addTearDown(fresh.close);
        expect(await _schema(db), await _schema(fresh));
      });
    }

    test('a value changed after the upgrade survives a second run', () async {
      final db = _openAt(1);
      addTearDown(db.close);
      await db.select(db.serverRows).get();
      await db.customStatement(
        "UPDATE app_state_rows SET value = 'other' "
        "WHERE \"key\" IN ('profiles.active', 'profile.default.active.sonarr')",
      );
      await adoptLegacyProfileState(db);
      final state = await _state(db);
      expect(state['profiles.active'], 'other');
      expect(state['profile.default.active.sonarr'], 'other');
    });

    test(
      'an empty database upgrades to one profile and no stray state',
      () async {
        final db = AppDatabase(
          NativeDatabase.memory(
            setup: (raw) {
              for (final sql in _schemaAt(1)) {
                raw.execute(sql);
              }
              raw.execute('PRAGMA user_version = 1');
            },
          ),
        );
        addTearDown(db.close);
        expect(await db.select(db.serverRows).get(), isEmpty);
        expect(await db.select(db.connectionProfileRows).get(), hasLength(1));
        expect(await _state(db), {'profiles.active': 'default'});
      },
    );

    test('a fresh install ends with exactly one built-in profile', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final profiles = await db.select(db.connectionProfileRows).get();
      expect(profiles, hasLength(1));
      expect(profiles.single.id, 'default');
      expect(profiles.single.name, isEmpty);
      expect(profiles.single.sortOrder, 0);
    });

    test('the migration file cannot reach the secret store', () {
      final source = File('lib/features/servers/data/profiles_migration.dart')
          .readAsStringSync();
      expect(source, isNot(contains('package:security')));
      expect(source, isNot(contains('SecretStore')));
    });
  });
}

/// A secret store that records every call, so a test can prove there were
/// none.
class _RecordingSecretStore extends InMemorySecretStore {
  final calls = <String>[];

  @override
  Future<String?> read(String key) {
    calls.add('read');
    return super.read(key);
  }

  @override
  Future<void> write(String key, String value) {
    calls.add('write');
    return super.write(key, value);
  }

  @override
  Future<void> delete(String key) {
    calls.add('delete');
    return super.delete(key);
  }

  @override
  Future<void> deleteAll() {
    calls.add('deleteAll');
    return super.deleteAll();
  }
}

/// The schema as drift wrote it before slot 7, for [version] 1 to 6 (the
/// slots 2 to 5 added no tables).
List<String> _schemaAt(int version) => [
  '''CREATE TABLE "server_rows" ("id" TEXT NOT NULL, "name" TEXT NOT NULL, "kind" TEXT NOT NULL, "address" TEXT NOT NULL, "alternate_address" TEXT NULL, "path_prefix" TEXT NOT NULL DEFAULT '', "auth_mode" TEXT NOT NULL, "header_names" TEXT NOT NULL DEFAULT '', "allow_cleartext" INTEGER NOT NULL DEFAULT 0 CHECK ("allow_cleartext" IN (0, 1)), "sort_order" INTEGER NOT NULL DEFAULT 0, "is_startup" INTEGER NOT NULL DEFAULT 0 CHECK ("is_startup" IN (0, 1)), PRIMARY KEY ("id"))''',
  '''CREATE TABLE "cached_payload_rows" ("server_id" TEXT NOT NULL, "key" TEXT NOT NULL, "json" TEXT NOT NULL, "fetched_at_ms" INTEGER NOT NULL, PRIMARY KEY ("server_id", "key"))''',
  '''CREATE TABLE "app_state_rows" ("key" TEXT NOT NULL, "value" TEXT NOT NULL, PRIMARY KEY ("key"))''',
  if (version >= 6) '''CREATE TABLE "pinned_marker_rows" ("pin_key" TEXT NOT NULL, PRIMARY KEY ("pin_key"))''',
];

/// Rows of an installed app: three servers of several kinds (`s2` is the
/// startup server), active servers, a switcher choice, preferences, a cached
/// payload and, from version 6, a pin marker.
List<String> _seed(int version) => [
  '''INSERT INTO server_rows (id, name, kind, address, auth_mode, sort_order, is_startup) VALUES
    ('s1', 'Example Sonarr', 'sonarr', 'https://sonarr.example', 'apiKey', 0, 0),
    ('s2', 'Example Radarr', 'radarr', 'https://radarr.example', 'apiKey', 1, 1),
    ('s3', 'Example qBittorrent', 'qbittorrent', 'https://qbit.example', 'basic', 2, 0)''',
  '''INSERT INTO app_state_rows ("key", value) VALUES
    ('active/sonarr', 's1'), ('active/radarr', 's2'),
    ('active/qbittorrent', 's3'),
    ('torrents.selected_kind', 'qbittorrent'),
    ('sonarr.selected_kind', 'sonarr'),
    ('rev/s1', '3'), ('sonarr.view_mode', 'grid')''',
  '''INSERT INTO cached_payload_rows (server_id, "key", json, fetched_at_ms)
    VALUES ('s1', 'sonarr.series', '[]', 1000)''',
  if (version >= 6)
    '''INSERT INTO pinned_marker_rows (pin_key) VALUES ('s1-pin')''',
];

/// A database as an app at schema [version] left it; opening it upgrades it.
AppDatabase _openAt(int version) => AppDatabase(
  NativeDatabase.memory(
    setup: (raw) {
      for (final sql in [..._schemaAt(version), ..._seed(version)]) {
        raw.execute(sql);
      }
      raw.execute('PRAGMA user_version = $version');
    },
  ),
);

Future<Map<String, String>> _state(AppDatabase db) async => {
  for (final r in await db.select(db.appStateRows).get()) r.key: r.value,
};

/// The schema and every table's rows, for equality checks.
Future<Map<String, Object?>> _dump(AppDatabase db) async {
  final out = <String, Object?>{'schema': await _schema(db)};
  final tables = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name",
      )
      .get();
  for (final t in tables.map((r) => r.read<String>('name'))) {
    final rows = await db
        .customSelect('SELECT * FROM "$t" ORDER BY ${_orderBy(t)}')
        .get();
    out[t] = [for (final r in rows) r.data];
  }
  return out;
}

String _orderBy(String table) => {
  'server_rows': 'id',
  'cached_payload_rows': 'server_id, "key"',
  'app_state_rows': '"key"',
  'pinned_marker_rows': 'pin_key',
  'connection_profile_rows': 'id',
}[table]!;

/// `sqlite_master` as it is stored (type, name, table and statement text).
Future<List<List<Object?>>> _schema(AppDatabase db) async => [
  for (final r
      in await db
          .customSelect(
            'SELECT type, name, tbl_name, sql FROM sqlite_master ORDER BY name',
          )
          .get())
    [r.data['type'], r.data['name'], r.data['tbl_name'], r.data['sql']],
];

/// Runs the real slots, then fails after slot 7 has done everything.
class _FailingUpgradeDatabase extends AppDatabase {
  _FailingUpgradeDatabase(super.e);

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) => runMigrations(
      m,
      this,
      from,
      to,
      steps: {
        ...migrationSteps,
        7: (m, db) async {
          await profilesMigration(m, db);
          throw StateError('injected failure');
        },
      },
    ),
  );
}

/// Opens without upgrading, to look at what a failed upgrade left.
class _InspectDatabase extends AppDatabase {
  _InspectDatabase(super.e);

  int? versionBefore;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {},
    beforeOpen: (details) async => versionBefore = details.versionBefore,
  );
}
