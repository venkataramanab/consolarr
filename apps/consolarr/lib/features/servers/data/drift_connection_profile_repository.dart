// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math';

import 'package:consolarr/features/servers/data/profile_scope.dart';
import 'package:consolarr/features/servers/data/profile_state_keys.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/domain/connection_profile_repository.dart';
import 'package:consolarr/features/servers/domain/server_repository.dart';
import 'package:consolarr/features/torrents/data/torrents_prefs.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:core/core.dart';
import 'package:drift/drift.dart';

/// [ConnectionProfileRepository] on drift.
///
/// It never touches the `SecretStore`: deleting a profile's servers goes
/// through [ServerRepository.delete], the one path that removes secrets, pins,
/// markers, cached payloads and per-server state.
class DriftConnectionProfileRepository implements ConnectionProfileRepository {
  DriftConnectionProfileRepository({
    required AppDatabase db,
    required ServerRepository servers,
    Random? random,
  }) : _db = db,
       _servers = servers,
       _scope = ProfileScope(db),
       _random = random ?? Random.secure();

  final AppDatabase _db;
  final ServerRepository _servers;
  final ProfileScope _scope;
  final Random _random;

  String _newId() => [
    for (var i = 0; i < 16; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  static ConnectionProfile _toProfile(ConnectionProfileRow r) =>
      ConnectionProfile(id: r.id, name: r.name, sortOrder: r.sortOrder);

  Future<List<ConnectionProfileRow>> _rows() =>
      (_db.select(_db.connectionProfileRows)..orderBy([
            (r) => OrderingTerm.asc(r.sortOrder),
            (r) => OrderingTerm.asc(r.id),
          ]))
          .get();

  // --- reads ----------------------------------------------------------------

  @override
  Stream<List<ConnectionProfile>> watchAll() =>
      (_db.select(_db.connectionProfileRows)..orderBy([
            (r) => OrderingTerm.asc(r.sortOrder),
            (r) => OrderingTerm.asc(r.id),
          ]))
          .watch()
          .map((rows) => [for (final r in rows) _toProfile(r)]);

  @override
  Future<List<ConnectionProfile>> loadAll() async => [
    for (final r in await _rows()) _toProfile(r),
  ];

  @override
  Future<ConnectionProfile> loadActive() => _active();

  @override
  Future<Map<String, int>> loadServerCounts() async =>
      _countsOf(await _countQuery().get());

  @override
  Stream<ConnectionProfile> watchActive() => _db
      .customSelect(
        // drift shares a stream between statements with the same text and
        // variables and keeps the `readsFrom` of the first one registered. A
        // text of its own keeps this from being tied to another query (the
        // servers list reads `SELECT 1` from the server rows).
        'SELECT 1 AS active_profile',
        readsFrom: {_db.appStateRows, _db.connectionProfileRows},
      )
      .watch()
      .asyncMap((_) => _active())
      .distinct();

  Future<ConnectionProfile> _active() async {
    final id = await _scope.activeId();
    final rows = await _rows();
    for (final r in rows) {
      if (r.id == id) return _toProfile(r);
    }
    // No profile row at all (never expected): the built-in one, unnamed.
    return const ConnectionProfile(
      id: defaultProfileId,
      name: '',
      sortOrder: 0,
    );
  }

  @override
  Stream<ProfileStartupMode> watchStartupMode() => _db
      .customSelect(
        // A text of its own, see [watchActive].
        'SELECT 1 AS startup_mode',
        readsFrom: {_db.appStateRows, _db.connectionProfileRows},
      )
      .watch()
      .asyncMap((_) => _startupMode())
      .distinct();

  Future<ProfileStartupMode> _startupMode() async {
    final row = await (_db.select(
      _db.appStateRows,
    )..where((r) => r.key.equals(ProfileStateKeys.startup))).getSingleOrNull();
    final value = row?.value;
    if (value == null || value == ProfileStateKeys.startupLast) {
      return const LastUsedProfile();
    }
    final exists = await _profileExists(value);
    return exists ? FixedProfile(value) : const LastUsedProfile();
  }

  late final Expression<int> _count = _db.serverRows.id.count();

  JoinedSelectStatement<$ServerRowsTable, ServerRow> _countQuery() =>
      _db.selectOnly(_db.serverRows)
        ..addColumns([_db.serverRows.connectionProfileId, _count])
        ..groupBy([_db.serverRows.connectionProfileId]);

  Map<String, int> _countsOf(List<TypedResult> rows) => {
    for (final r in rows)
      r.read(_db.serverRows.connectionProfileId)!: r.read(_count) ?? 0,
  };

  @override
  Stream<Map<String, int>> watchServerCounts() =>
      _countQuery().watch().map(_countsOf);

  Future<bool> _profileExists(String id) async =>
      await (_db.select(
        _db.connectionProfileRows,
      )..where((r) => r.id.equals(id))).getSingleOrNull() !=
      null;

  // --- writes ---------------------------------------------------------------

  @override
  Future<Result<ConnectionProfile>> create(String name) async {
    final check = checkProfileName(name);
    if (check.name == null) return Result.err(_nameError(check.problem!));
    return _db.transaction(() async {
      final max = _db.connectionProfileRows.sortOrder.max();
      final top = await (_db.selectOnly(
        _db.connectionProfileRows,
      )..addColumns([max])).getSingle();
      final order = (top.read(max) ?? -1) + 1;
      final id = _newId();
      await _db
          .into(_db.connectionProfileRows)
          .insert(
            ConnectionProfileRowsCompanion.insert(
              id: id,
              name: check.name!,
              sortOrder: Value(order),
            ),
          );
      return Result.ok(
        ConnectionProfile(id: id, name: check.name!, sortOrder: order),
      );
    });
  }

  @override
  Future<Result<ConnectionProfile>> rename(String id, String name) async {
    final check = checkProfileName(name);
    if (check.name == null) return Result.err(_nameError(check.problem!));
    final updated =
        await (_db.update(_db.connectionProfileRows)
              ..where((r) => r.id.equals(id)))
            .write(ConnectionProfileRowsCompanion(name: Value(check.name!)));
    if (updated == 0) {
      return const Result.err(
        AppError(ErrorCategory.notFound, debugDetail: 'unknown_profile'),
      );
    }
    final row = await (_db.select(
      _db.connectionProfileRows,
    )..where((r) => r.id.equals(id))).getSingle();
    return Result.ok(_toProfile(row));
  }

  static AppError _nameError(ProfileNameProblem problem) =>
      AppError(ErrorCategory.parseError, debugDetail: problem.name);

  @override
  Future<void> reorder(List<String> idsInOrder) => _db.transaction(() async {
    final rows = await _rows();
    final known = {for (final r in rows) r.id};
    final ordered = <String>[...idsInOrder.where(known.contains).toSet()];
    ordered.addAll(rows.map((r) => r.id).where((i) => !ordered.contains(i)));
    for (var i = 0; i < ordered.length; i++) {
      await (_db.update(_db.connectionProfileRows)
            ..where((r) => r.id.equals(ordered[i])))
          .write(ConnectionProfileRowsCompanion(sortOrder: Value(i)));
    }
  });

  Future<void> _putState(String key, String value) => _db
      .into(_db.appStateRows)
      .insertOnConflictUpdate(
        AppStateRowsCompanion.insert(key: key, value: value),
      );

  @override
  Future<void> setActive(String id) async {
    if (!await _profileExists(id)) return;
    await _putState(ProfileStateKeys.active, id);
  }

  @override
  Future<void> setStartupMode(ProfileStartupMode mode) =>
      _putState(ProfileStateKeys.startup, switch (mode) {
        LastUsedProfile() => ProfileStateKeys.startupLast,
        FixedProfile(:final profileId) => profileId,
      });

  @override
  Future<void> moveServer(String serverId, String profileId) async {
    await _db.transaction(() async {
      if (!await _profileExists(profileId)) return;
      final row = await (_db.select(
        _db.serverRows,
      )..where((r) => r.id.equals(serverId))).getSingleOrNull();
      if (row == null || row.connectionProfileId == profileId) return;
      await _leaveProfile(row.connectionProfileId, [serverId]);
      final max = _db.serverRows.sortOrder.max();
      final top = await (_db.selectOnly(
        _db.serverRows,
      )..addColumns([max])).getSingle();
      // Last in the new profile; never the startup server there (at most one
      // per profile).
      await (_db.update(
        _db.serverRows,
      )..where((r) => r.id.equals(serverId))).write(
        ServerRowsCompanion(
          connectionProfileId: Value(profileId),
          sortOrder: Value((top.read(max) ?? -1) + 1),
          isStartup: const Value(false),
        ),
      );
    });
  }

  /// Forgets what made [serverIds] the active server of a kind in [profileId].
  Future<void> _leaveProfile(String profileId, List<String> serverIds) async {
    final prefix = '${ProfileStateKeys.prefix}$profileId.active.';
    await (_db.delete(
      _db.appStateRows,
    )..where((r) => r.key.like('$prefix%') & r.value.isIn(serverIds))).go();
  }

  /// Why [servers] cannot be applied when deleting [id] given the current
  /// [profiles], or `null` when the delete may go ahead.
  static ProfileDeleteOutcome? _refusal(
    List<ConnectionProfileRow> profiles,
    String id,
    ProfileDeletion servers,
  ) {
    if (!profiles.any((r) => r.id == id)) {
      return ProfileDeleteOutcome.unknownProfile;
    }
    if (profiles.length == 1) return ProfileDeleteOutcome.lastProfile;
    if (servers is MoveServersTo &&
        (servers.profileId == id ||
            !profiles.any((r) => r.id == servers.profileId))) {
      return ProfileDeleteOutcome.invalidTarget;
    }
    return null;
  }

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
    // A pre-check, so the per-server deletion below never runs for a delete
    // that is refused anyway. It is not authoritative: another delete can land
    // before the transaction, which checks again.
    final early = _refusal(await _rows(), id, servers);
    if (early != null) return ProfileDeleteResult(early);

    if (servers is DeleteServers) {
      // The one existing deletion path: secrets, pins, markers, cache, state.
      final serverIds = [
        for (final r in await (_db.select(
          _db.serverRows,
        )..where((r) => r.connectionProfileId.equals(id))).get())
          r.id,
      ];
      for (final serverId in serverIds) {
        await _servers.delete(serverId);
      }
    }

    return _db.transaction(() async {
      // Authoritative: read and check again inside the transaction, so two
      // deletes at once cannot both pass on a stale list.
      final profiles = await _rows();
      final refused = _refusal(profiles, id, servers);
      if (refused != null) return ProfileDeleteResult(refused);
      final target = switch (servers) {
        MoveServersTo(:final profileId) => profileId,
        DeleteServers() => null,
      };
      if (target != null) {
        final serverIds = [
          for (final r in await (_db.select(
            _db.serverRows,
          )..where((r) => r.connectionProfileId.equals(id))).get())
            r.id,
        ];
        for (final serverId in serverIds) {
          await moveServer(serverId, target);
        }
      }
      // Servers that appeared while deleting (a concurrent save) are not
      // orphaned: they join the target, else the first remaining profile.
      final fallback = target ?? profiles.firstWhere((r) => r.id != id).id;
      await (_db.update(_db.serverRows)
            ..where((r) => r.connectionProfileId.equals(id)))
          .write(ServerRowsCompanion(connectionProfileId: Value(fallback)));

      final activeId = await _scope.activeId();
      final stored =
          await (_db.select(_db.appStateRows)
                ..where((r) => r.key.equals(ProfileStateKeys.startup)))
              .getSingleOrNull();
      await (_db.delete(
        _db.connectionProfileRows,
      )..where((r) => r.id.equals(id))).go();
      // Everything keyed by the profile id.
      final scoped = await (_db.select(
        _db.appStateRows,
      )..where((r) => r.key.like('${ProfileStateKeys.prefix}%'))).get();
      final own = '${ProfileStateKeys.prefix}$id.';
      final dropped = [
        for (final r in scoped)
          if (r.key.startsWith(own)) r.key,
      ];
      if (dropped.isNotEmpty) {
        await (_db.delete(
          _db.appStateRows,
        )..where((r) => r.key.isIn(dropped))).go();
      }
      if (activeId == id) {
        await _putState(ProfileStateKeys.active, fallback);
        // The live torrent kind still shows the deleted profile's choice:
        // show the fallback profile's own (none when it has none).
        await TorrentsPrefs(_db).restoreSelectedKindOf(fallback);
      }
      if (stored?.value == id) {
        await _putState(ProfileStateKeys.startup, ProfileStateKeys.startupLast);
      }
      return ProfileDeleteResult(
        ProfileDeleteOutcome.deleted,
        wasActive: activeId == id,
      );
    });
  }
}
