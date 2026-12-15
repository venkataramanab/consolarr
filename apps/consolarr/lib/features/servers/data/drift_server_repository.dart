// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math';

import 'package:consolarr/features/servers/data/profile_scope.dart';
import 'package:consolarr/features/servers/data/profile_state_keys.dart';
import 'package:consolarr/features/servers/data/server_secret_keys.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/servers/domain/server_repository.dart';
import 'package:consolarr/src/database/server_scoped_state.dart';
import 'package:consolarr/src/cache/payload_cache.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:core/core.dart';
import 'package:drift/drift.dart';
import 'package:security/security.dart';

/// [ServerRepository] on drift (profiles) and `SecretStore` (secrets).
///
/// Credential fields of a [ServerDraft]: `null` keeps the stored secret, an
/// empty string deletes it, any other value replaces it.
class DriftServerRepository implements ServerRepository {
  DriftServerRepository({
    required AppDatabase db,
    required SecretStore secrets,
    required PayloadCache cache,
    this.onServerAdded,
    Random? random,
  }) : _db = db,
       _secrets = secrets,
       _cache = cache,
       _scope = ProfileScope(db),
       _random = random ?? Random.secure();

  final AppDatabase _db;
  final SecretStore _secrets;
  final PayloadCache _cache;
  final ProfileScope _scope;
  final Random _random;

  /// Called once for each newly created server (not for edits).
  final void Function(ServerProfile profile)? onServerAdded;

  String _newId() => [
    for (var i = 0; i < 16; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  // --- reads ----------------------------------------------------------------

  @override
  Stream<List<ServerEntry>> watchAll() {
    // Re-read when a server row changes (also the secure-storage reset, which
    // touches the rows to refresh "credentials needed") or when the active
    // profile changes; unrelated app-state writes do not trigger it.
    //
    // The active-profile stream's first value is not dropped blindly: a change
    // between subscribing and that value would be lost. Instead each
    // active-profile value is skipped only when the list was already read for
    // that very profile.
    String? readFor;
    final changes = _merge<String?>([
      _db
          .customSelect(
            // A text of its own: drift shares a stream between statements
            // with the same text and variables and keeps the `readsFrom` of
            // the first one registered (see [watchConnectionKey]).
            'SELECT 1 AS servers_list',
            readsFrom: {_db.serverRows},
          )
          .watch()
          .map((_) => null),
      _scope.watchActiveId(),
    ]);
    return changes
        .asyncMap((trigger) async {
          if (trigger != null && trigger == readFor) return null;
          final profileId = await _scope.activeId();
          readFor = profileId;
          final rows =
              await (_db.select(_db.serverRows)
                    ..where((r) => r.connectionProfileId.equals(profileId))
                    ..orderBy([(r) => OrderingTerm.asc(r.sortOrder)]))
                  .get();
          return _entries(rows);
        })
        .where((list) => list != null)
        .cast<List<ServerEntry>>();
  }

  @override
  Stream<List<ServerEntry>> watchEverything() {
    final query = _db.select(_db.serverRows)
      ..orderBy([(r) => OrderingTerm.asc(r.sortOrder)]);
    return query.watch().asyncMap(_entries);
  }

  Future<List<ServerEntry>> _entries(List<ServerRow> rows) async {
    final out = <ServerEntry>[];
    for (final row in rows) {
      final entry = await _toEntry(row);
      if (entry != null) out.add(entry);
    }
    return out;
  }

  @override
  Future<ServerEntry?> find(String id) async {
    final row = await (_db.select(
      _db.serverRows,
    )..where((r) => r.id.equals(id))).getSingleOrNull();
    return row == null ? null : _toEntry(row);
  }

  /// Rows that no longer parse (hand-edited, future schema) are skipped, not
  /// fatal.
  Future<ServerEntry?> _toEntry(ServerRow row) async {
    final kind = ServiceKind.values.asNameMap()[row.kind];
    final mode = AuthMode.values.asNameMap()[row.authMode];
    if (kind == null || mode == null) return null;
    final profile = ServerProfile.parse(
      id: row.id,
      name: row.name,
      kind: kind,
      address: row.address,
      pathPrefix: row.pathPrefix,
      authMode: mode,
      allowCleartext: row.allowCleartext,
      headerNames: _splitNames(row.headerNames),
      alternateAddress: row.alternateAddress,
    ).valueOrNull;
    if (profile == null) return null;
    return ServerEntry(
      profile: profile,
      sortOrder: row.sortOrder,
      isStartup: row.isStartup,
      needsCredentials: await _needsCredentials(profile),
      hasApiKey: !await _missingAny([ServerSecretKeys.apiKey(profile.id)]),
      connectionProfileId: row.connectionProfileId,
      proxyLogin:
          profile.kind.isArr &&
          !await _missingAny([
            ServerSecretKeys.username(profile.id),
            ServerSecretKeys.password(profile.id),
          ]),
    );
  }

  static List<String> _splitNames(String s) =>
      s.isEmpty ? const [] : s.split('\n');

  /// Credential path: an unreadable store reads as "no secret", which the UI
  /// answers with a re-entry prompt. (The pin path must NOT do this.)
  Future<String?> _read(String key) async {
    try {
      return await _secrets.read(key);
    } on SecretStoreUnavailable {
      return null;
    }
  }

  Future<bool> _missingAny(List<String> keys) async {
    for (final key in keys) {
      if ((await _read(key))?.isNotEmpty != true) return true;
    }
    return false;
  }

  Future<bool> _needsCredentials(ServerProfile p) async {
    Future<bool> missing(String key) async =>
        (await _read(key))?.isNotEmpty != true;
    // Sonarr and Radarr always need their API key, whatever mode an older
    // version saved them in.
    if (p.kind.isArr && await missing(ServerSecretKeys.apiKey(p.id))) {
      return true;
    }
    switch (p.authMode) {
      case AuthMode.none:
        break;
      case AuthMode.apiKey:
        if (await missing(ServerSecretKeys.apiKey(p.id))) return true;
      case AuthMode.basic:
        if (await missing(ServerSecretKeys.username(p.id)) ||
            await missing(ServerSecretKeys.password(p.id))) {
          return true;
        }
    }
    for (final name in p.headerNames) {
      if (await missing(ServerSecretKeys.header(p.id, name))) return true;
    }
    return false;
  }

  @override
  Future<ServerCredentials> loadCredentials(ServerProfile profile) async {
    final id = profile.id;
    final headers = <HeaderEntry>[];
    for (final name in profile.headerNames) {
      final v = await _read(ServerSecretKeys.header(id, name));
      if (v != null) headers.add(HeaderEntry(name: name, value: v));
    }
    return ServerCredentials(
      apiKey: await _read(ServerSecretKeys.apiKey(id)),
      username: await _read(ServerSecretKeys.username(id)),
      password: await _read(ServerSecretKeys.password(id)),
      headers: headers,
    );
  }

  // --- writes ---------------------------------------------------------------

  @override
  Future<Result<ServerEntry>> save(ServerDraft draft) async {
    final id = draft.id ?? _newId();
    // The editor may pre-assign an id for a new server (so a certificate pin
    // made during the connection test belongs to the saved server); an id that
    // is not stored yet is still a new server.
    final isNew = draft.id == null || await find(id) == null;
    final headers = draft.credentials.headers;
    final existing = isNew ? null : await find(id);
    final parsed = ServerProfile.parse(
      id: id,
      name: draft.name.trim(),
      kind: draft.kind,
      address: draft.address,
      pathPrefix: draft.pathPrefix,
      authMode: draft.authMode,
      allowCleartext: draft.allowCleartext,
      headerNames: [for (final h in headers) h.name],
      // The editor has no field for it yet: keep what is stored.
      alternateAddress: existing?.profile.alternateAddress?.toString(),
    );
    final profile = parsed.valueOrNull;
    if (profile == null) return Result.err(parsed.errorOrNull!);

    final previous = existing?.profile;
    if (previous != null && _identityChanged(previous, profile)) {
      await _forgetIdentity(previous);
      if (_originChanged(previous, profile)) {
        await _deleteSecrets(id, previous.headerNames);
      }
    }
    final sortOrder = existing?.sortOrder ?? await _nextSortOrder();
    // The profile is resolved and the row written in one transaction, so a
    // profile deleted in between cannot leave the server with a dangling id:
    // a gone profile falls back to the first one.
    await _db.transaction(() async {
      var profileId = existing?.connectionProfileId;
      if (profileId != null) {
        final stillThere = await (_db.select(
          _db.connectionProfileRows,
        )..where((r) => r.id.equals(profileId!))).getSingleOrNull();
        if (stillThere == null) profileId = null;
      }
      profileId ??= await _scope.activeId();
      await _db
          .into(_db.serverRows)
          .insertOnConflictUpdate(
            ServerRowsCompanion.insert(
              id: id,
              name: profile.name,
              kind: profile.kind.name,
              address: profile.address.toString(),
              alternateAddress: Value(profile.alternateAddress?.toString()),
              pathPrefix: Value(profile.pathPrefix),
              authMode: profile.authMode.name,
              headerNames: Value(profile.headerNames.join('\n')),
              allowCleartext: Value(profile.allowCleartext),
              sortOrder: Value(sortOrder),
              isStartup: Value(existing?.isStartup ?? false),
              connectionProfileId: Value(profileId),
            ),
          );
    });

    await _writeSecrets(profile, draft.credentials, existing?.profile);
    await _bumpRevision(id);
    if (isNew) onServerAdded?.call(profile);
    return Result.ok((await find(id))!);
  }

  static bool _identityChanged(ServerProfile a, ServerProfile b) =>
      a.kind != b.kind ||
      a.address != b.address ||
      a.pathPrefix != b.pathPrefix;

  static bool _originChanged(ServerProfile a, ServerProfile b) =>
      a.address.scheme != b.address.scheme ||
      a.address.host.toLowerCase() != b.address.host.toLowerCase() ||
      a.address.port != b.address.port;

  /// Cached payloads and certificate pins belong to the old identity.
  Future<void> _forgetIdentity(ServerProfile old) async {
    await _cache.deleteForServer(old.id);
    await _deletePins(old.id, [old.address, old.alternateAddress]);
  }

  Future<void> _deletePins(String id, List<Uri?> addresses) async {
    for (final uri in addresses) {
      if (uri == null) continue;
      try {
        final storageKey = PinKey(
          profileId: id,
          host: uri.host,
          port: uri.port,
        ).storageKey;
        await _secrets.delete(storageKey);
        await (_db.delete(
          _db.pinnedMarkerRows,
        )..where((r) => r.pinKey.equals(storageKey))).go();
      } on ArgumentError {
        // An address that cannot form a pin key has no pin to remove.
      }
    }
  }

  Future<void> _deleteSecrets(String id, List<String> headerNames) async {
    await _secrets.delete(ServerSecretKeys.apiKey(id));
    await _secrets.delete(ServerSecretKeys.username(id));
    await _secrets.delete(ServerSecretKeys.password(id));
    for (final name in headerNames) {
      await _secrets.delete(ServerSecretKeys.header(id, name));
    }
  }

  /// The app-state key holding a server's connection revision.
  static String revisionKey(String id) => 'rev/$id';

  static String _revisionKey(String id) => revisionKey(id);

  Future<int> _revision(String id) async {
    final row = await (_db.select(
      _db.appStateRows,
    )..where((r) => r.key.equals(_revisionKey(id)))).getSingleOrNull();
    return int.tryParse(row?.value ?? '') ?? 0;
  }

  Future<void> _bumpRevision(String id) async => _db
      .into(_db.appStateRows)
      .insertOnConflictUpdate(
        AppStateRowsCompanion.insert(
          key: _revisionKey(id),
          value: '${await _revision(id) + 1}',
        ),
      );

  Future<int> _nextSortOrder() async {
    final max = _db.serverRows.sortOrder.max();
    final row = await (_db.selectOnly(
      _db.serverRows,
    )..addColumns([max])).getSingle();
    final current = row.read(max);
    return current == null ? 0 : current + 1;
  }

  Future<void> _put(String key, String? value) async {
    if (value == null) return;
    if (value.isEmpty) {
      await _secrets.delete(key);
    } else {
      await _secrets.write(key, value);
    }
  }

  Future<void> _writeSecrets(
    ServerProfile p,
    ServerCredentials c,
    ServerProfile? previous,
  ) async {
    final id = p.id;
    // Secrets of an auth mode that is no longer used must not linger. An arr
    // server keeps its API key in every mode and may carry a proxy login.
    if (p.authMode != AuthMode.apiKey && !p.kind.isArr) {
      await _secrets.delete(ServerSecretKeys.apiKey(id));
    } else {
      await _put(ServerSecretKeys.apiKey(id), c.apiKey);
    }
    if (p.authMode != AuthMode.basic && !p.kind.isArr) {
      await _secrets.delete(ServerSecretKeys.username(id));
      await _secrets.delete(ServerSecretKeys.password(id));
    } else {
      await _put(ServerSecretKeys.username(id), c.username);
      await _put(ServerSecretKeys.password(id), c.password);
    }
    for (final h in c.headers) {
      await _put(ServerSecretKeys.header(id, h.name), h.value);
    }
    final keep = p.headerNames.map((n) => n.toLowerCase()).toSet();
    for (final old in previous?.headerNames ?? const <String>[]) {
      if (!keep.contains(old.toLowerCase())) {
        await _secrets.delete(ServerSecretKeys.header(id, old));
      }
    }
  }

  @override
  Future<void> delete(String id) async {
    // Work from the raw row, not the parsed profile: a row that no longer
    // parses (hand-edited, future schema) must still be removable together
    // with its secrets.
    final row = await (_db.select(
      _db.serverRows,
    )..where((r) => r.id.equals(id))).getSingleOrNull();
    if (row != null) {
      await _deleteSecrets(id, _splitNames(row.headerNames));
      // Removing a pin is not creating one; no confirmation is involved.
      await _deletePins(id, [
        Uri.tryParse(row.address),
        if (row.alternateAddress != null) Uri.tryParse(row.alternateAddress!),
      ]);
    }
    await _cache.deleteForServer(id);
    await (_db.delete(_db.serverRows)..where((r) => r.id.equals(id))).go();
    await (_db.delete(
      _db.appStateRows,
    )..where((r) => r.key.equals(_revisionKey(id)))).go();
    // Per-server state of other features (for example a Deluge daemon host).
    await (_db.delete(
      _db.appStateRows,
    )..where((r) => r.key.isIn(serverScopedStateKeys(id)))).go();
    // The server is no longer the active one of its kind, in any profile (and
    // in the key the pre-profile build wrote).
    await (_db.delete(_db.appStateRows)..where(
          (r) =>
              r.value.equals(id) &
              (r.key.like('profile.%.active.%') | r.key.like('active/%')),
        ))
        .go();
  }

  @override
  Future<void> reorder(List<String> idsInOrder) async {
    await _db.transaction(() async {
      final profileId = await _scope.activeId();
      final rows =
          await (_db.select(_db.serverRows)
                ..where((r) => r.connectionProfileId.equals(profileId))
                ..orderBy([(r) => OrderingTerm.asc(r.sortOrder)]))
              .get();
      final byId = {for (final r in rows) r.id: r};
      final ordered = <String>[...idsInOrder.where(byId.containsKey).toSet()];
      ordered.addAll(rows.map((r) => r.id).where((i) => !ordered.contains(i)));
      for (var i = 0; i < ordered.length; i++) {
        await (_db.update(_db.serverRows)
              ..where((r) => r.id.equals(ordered[i])))
            .write(ServerRowsCompanion(sortOrder: Value(i)));
      }
    });
  }

  @override
  Future<void> setStartup(String? id) async {
    await _db.transaction(() async {
      final profileId = await _scope.activeId();
      await (_db.update(_db.serverRows)
            ..where((r) => r.connectionProfileId.equals(profileId)))
          .write(const ServerRowsCompanion(isStartup: Value(false)));
      if (id != null) {
        await (_db.update(_db.serverRows)..where(
              (r) => r.id.equals(id) & r.connectionProfileId.equals(profileId),
            ))
            .write(const ServerRowsCompanion(isStartup: Value(true)));
      }
    });
  }

  @override
  Future<void> setActive(ServiceKind kind, String id) async {
    final profileId = await _scope.activeId();
    await _db
        .into(_db.appStateRows)
        .insertOnConflictUpdate(
          AppStateRowsCompanion.insert(
            key: ProfileStateKeys.activeServer(profileId, kind),
            value: id,
          ),
        );
  }

  @override
  Stream<ConnectionKey> watchConnectionKey(ServiceKind kind) {
    Future<ConnectionKey> current() async {
      final id = await activeId(kind);
      return ConnectionKey(id, id == null ? 0 : await _revision(id));
    }

    return _db
        .customSelect(
          // drift shares a stream between statements with the same text and
          // variables and keeps the `readsFrom` of the first one registered.
          // With the servers list's text, this stream would only follow
          // server rows and miss `setActive`, which writes app state only.
          'SELECT 1 AS connection_key',
          readsFrom: {
            _db.serverRows,
            _db.appStateRows,
            _db.connectionProfileRows,
          },
        )
        .watch()
        .asyncMap((_) => current())
        .distinct();
  }

  @override
  Future<String?> activeId(ServiceKind kind) async {
    final profileId = await _scope.activeId();
    final state =
        await (_db.select(_db.appStateRows)..where(
              (r) =>
                  r.key.equals(ProfileStateKeys.activeServer(profileId, kind)),
            ))
            .getSingleOrNull();
    final rows =
        await (_db.select(_db.serverRows)
              ..where(
                (r) =>
                    r.kind.equals(kind.name) &
                    r.connectionProfileId.equals(profileId),
              )
              ..orderBy([(r) => OrderingTerm.asc(r.sortOrder)]))
            .get();
    if (state != null && rows.any((r) => r.id == state.value)) {
      return state.value;
    }
    return rows.isEmpty ? null : rows.first.id;
  }
}

/// Emits whenever any of [sources] emits (all are listened to together).
Stream<T> _merge<T>(List<Stream<T>> sources) {
  late StreamController<T> controller;
  final subs = <StreamSubscription<T>>[];
  controller = StreamController<T>(
    onListen: () {
      var open = sources.length;
      for (final source in sources) {
        subs.add(
          source.listen(
            controller.add,
            onError: controller.addError,
            onDone: () {
              if (--open == 0) controller.close();
            },
          ),
        );
      }
    },
    onPause: () {
      for (final s in subs) {
        s.pause();
      }
    },
    onResume: () {
      for (final s in subs) {
        s.resume();
      }
    },
    onCancel: () async {
      await Future.wait([for (final s in subs) s.cancel()]);
      subs.clear();
    },
  );
  return controller.stream;
}
