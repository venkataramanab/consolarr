// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:drift/drift.dart';

/// Schema version 7: connection profiles (SRV-16).
///
/// 1. creates `connection_profile_rows`;
/// 2. adds `server_rows.connection_profile_id` (existing servers read
///    `default`);
/// 3. inserts the built-in profile ([ensureDefaultProfile]);
/// 4. copies the per-kind active server and each switcher's selected kind
///    into the keys of the `default` profile;
/// 5. makes `default` the active profile.
///
/// Additive and idempotent: nothing is dropped or rewritten, the old
/// `active/<kind>` keys stay through 0.2.x, and a value that already exists is
/// never overwritten. It takes no secret-store parameter, so it cannot read,
/// write or delete a secret.
Future<void> profilesMigration(Migrator m, AppDatabase db) async {
  // Each statement is guarded, so running the step again changes nothing.
  if (!await _hasTable(db, 'connection_profile_rows')) {
    await m.createTable(db.connectionProfileRows);
  }
  if (!await _hasColumn(db, 'server_rows', 'connection_profile_id')) {
    await m.addColumn(db.serverRows, db.serverRows.connectionProfileId);
  }
  await ensureDefaultProfile(db);
  await adoptLegacyProfileState(db);
}

Future<bool> _hasTable(AppDatabase db, String table) async =>
    (await db
            .customSelect(
              "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?1",
              variables: [Variable<String>(table)],
            )
            .get())
        .isNotEmpty;

Future<bool> _hasColumn(AppDatabase db, String table, String column) async =>
    (await db.customSelect('PRAGMA table_info("$table")').get()).any(
      (row) => row.read<String>('name') == column,
    );

/// Inserts the built-in profile (id `default`, empty name) when it is missing.
/// Called by `onCreate` (fresh installs) and by [profilesMigration].
Future<void> ensureDefaultProfile(AppDatabase db) => db
    .into(db.connectionProfileRows)
    .insert(
      ConnectionProfileRowsCompanion.insert(
        id: defaultProfileId,
        name: '',
        sortOrder: const Value(0),
      ),
      mode: InsertMode.insertOrIgnore,
    );

/// Steps 4 and 5 of [profilesMigration], separate so a test can run them
/// again: copies the pre-profile keys into the `default` profile and marks it
/// active. Uses `INSERT OR IGNORE`, so a value the user has since changed
/// stays.
Future<void> adoptLegacyProfileState(AppDatabase db) async {
  const state = 'app_state_rows';
  const prefix = 'profile.$defaultProfileId.';
  // `active/<kind>` -> `profile.default.active.<kind>` (7 = length('active/')).
  await db.customStatement(
    'INSERT OR IGNORE INTO $state ("key", value) '
    "SELECT '${prefix}active.' || substr(\"key\", 8), value FROM $state "
    "WHERE \"key\" GLOB 'active/*'",
  );
  // `<destination>.selected_kind` -> `profile.default.<destination>.selected_kind`
  // (keys already profile-scoped are left alone).
  await db.customStatement(
    'INSERT OR IGNORE INTO $state ("key", value) '
    "SELECT '$prefix' || \"key\", value FROM $state "
    "WHERE \"key\" GLOB '*.selected_kind' AND \"key\" NOT GLOB 'profile.*'",
  );
  await db.customStatement(
    'INSERT OR IGNORE INTO $state ("key", value) '
    "VALUES ('profiles.active', '$defaultProfileId')",
  );
}

/// Repairs what must always hold: at least one profile exists, and every
/// server's profile id names one. An empty table gets the built-in profile
/// back; a server whose profile is gone joins the first profile (by order).
/// Run when the database is opened, not on every read; it changes nothing on a
/// healthy database.
Future<void> healProfiles(AppDatabase db) => db.transaction(() async {
  final any = await db
      .customSelect('SELECT 1 FROM connection_profile_rows LIMIT 1')
      .get();
  if (any.isEmpty) await ensureDefaultProfile(db);
  await db.customStatement(
    'UPDATE server_rows SET connection_profile_id = ('
    'SELECT id FROM connection_profile_rows ORDER BY sort_order, id LIMIT 1) '
    'WHERE connection_profile_id NOT IN '
    '(SELECT id FROM connection_profile_rows)',
  );
});
