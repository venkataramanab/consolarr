// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/data/profile_state_keys.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:drift/drift.dart';

/// Which connection profile is active, resolved in one query: the stored id
/// when a profile with that id exists, else the first profile by order, else
/// the built-in id. It never falls back to "all servers".
class ProfileScope {
  const ProfileScope(this._db);

  final AppDatabase _db;

  static const _sql =
      'SELECT COALESCE('
      '(SELECT value FROM app_state_rows WHERE "key" = ?1 '
      'AND value IN (SELECT id FROM connection_profile_rows)), '
      '(SELECT id FROM connection_profile_rows ORDER BY sort_order, id LIMIT 1), '
      '?2) AS id';

  Selectable<QueryRow> _query({required Set<ResultSetImplementation> reads}) =>
      _db.customSelect(
        _sql,
        variables: [
          Variable<String>(ProfileStateKeys.active),
          Variable<String>(defaultProfileId),
        ],
        readsFrom: reads,
      );

  /// The id of the active profile.
  Future<String> activeId() async =>
      (await _query(reads: const {}).getSingle()).read<String>('id');

  /// The id of the active profile, again whenever it changes.
  Stream<String> watchActiveId() =>
      _query(reads: {_db.appStateRows, _db.connectionProfileRows})
          .watch()
          .map((rows) => rows.single.read<String>('id'))
          .distinct();
}
