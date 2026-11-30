// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:core/core.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';

/// Server profiles (drift) and their secrets (`SecretStore`).
///
/// Contract:
///  * `save` validates through `ServerProfile.parse` (credentials or query
///    strings in the address are rejected with `parse_error`), writes the row
///    and then the secrets (`<id>/api_key`, `<id>/username`, `<id>/password`,
///    `<id>/header/<name>`); secrets of an auth mode no longer used are
///    deleted.
///  * `delete` removes the row, its secrets, its pins and its cached payloads;
///    it always completes, even for a row that no longer parses.
///  * Servers belong to exactly one connection profile. `watchAll`, `reorder`,
///    `setStartup`, `setActive`, `activeId` and `watchConnectionKey` act on
///    the active profile only; new servers join it. `watchEverything` and
///    `find` span every profile. Server ids are unique across profiles.
///  * A missing or unreadable secret never throws: the entry reports
///    `needsCredentials`.
///  * Editing a server's identity (kind, address, path prefix) clears its
///    cached payloads and its old pins; changing the origin (scheme, host or
///    port) also drops every stored secret that the draft does not re-supply,
///    so credentials are never sent to a changed origin.
abstract interface class ServerRepository {
  /// The servers of the active profile, in order. With one profile this is
  /// every server.
  Stream<List<ServerEntry>> watchAll();

  /// The servers of every profile (diagnostics scrub, cache prune, secure
  /// storage reset).
  Stream<List<ServerEntry>> watchEverything();

  Future<ServerEntry?> find(String id);

  Future<Result<ServerEntry>> save(ServerDraft draft);

  Future<void> delete(String id);

  /// Persists the given order of the active profile's servers (ids not listed
  /// keep their relative order after; ids of other profiles are ignored).
  Future<void> reorder(List<String> idsInOrder);

  /// The server opened on launch in the active profile (at most one per
  /// profile); `null` clears it. A server of another profile is ignored.
  Future<void> setStartup(String? id);

  /// The server used by default for [kind] in the active profile (SRV-01 "set
  /// active").
  Future<void> setActive(ServiceKind kind, String id);

  /// The active server id for [kind] in the active profile; falls back to the
  /// first server of that kind there, or `null` when none exists.
  Future<String?> activeId(ServiceKind kind);

  /// The active server of [kind] plus a revision bumped by every `save`.
  /// Emits the current value on listen and again whenever the active server
  /// or the saved data of any server changes (distinct values only).
  Stream<ConnectionKey> watchConnectionKey(ServiceKind kind);

  /// Stored secrets for [profile]; missing values are `null`/absent.
  Future<ServerCredentials> loadCredentials(ServerProfile profile);
}

/// Runs the lightweight status/version query for a draft or stored server
/// (SRV-05, SRV-10). Never throws: failures are [ConnectionTestFailure].
abstract interface class ConnectionTester {
  Future<ConnectionTestOutcome> test(
    ServerProfile profile,
    ServerCredentials credentials,
  );
}
