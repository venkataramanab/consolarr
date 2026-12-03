// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:core/core.dart';

/// Connection profiles (SRV-16) and which one is active.
///
/// Contract:
///  * At least one profile always exists; the last one cannot be deleted.
///  * `create` and `rename` validate with `checkProfileName` and report a
///    refused name as `parse_error` (the detail is the `ProfileNameProblem`
///    name). Names never appear in logs.
///  * The active profile is the stored one; when that is missing or points at
///    nothing, the first profile by order. It is never "all servers".
///  * `delete` with `DeleteServers` goes through `ServerRepository.delete` for
///    each server; with `MoveServersTo` the server ids stay, so pins and
///    secrets follow.
///  * Nothing here reads or writes a secret directly.
abstract interface class ConnectionProfileRepository {
  /// Every profile, in order.
  Stream<List<ConnectionProfile>> watchAll();

  /// The active profile.
  Stream<ConnectionProfile> watchActive();

  Future<Result<ConnectionProfile>> create(String name);

  Future<Result<ConnectionProfile>> rename(String id, String name);

  /// Persists the given order (ids not listed keep their relative order
  /// after).
  Future<void> reorder(List<String> idsInOrder);

  /// Makes [id] the active profile; an unknown id is ignored.
  ///
  /// Storage only. It does not clear images, bump the profile epoch, go back
  /// to the root, close the old clients or hand the live torrent kind over.
  /// UI callers must go through `ProfileSwitcher.switchTo`.
  Future<void> setActive(String id);

  Stream<ProfileStartupMode> watchStartupMode();

  /// A [FixedProfile] naming a profile that does not exist reads as
  /// [LastUsedProfile].
  Future<void> setStartupMode(ProfileStartupMode mode);

  /// Moves a server to [profileId], keeping its id. Does nothing for an
  /// unknown server or profile.
  Future<void> moveServer(String serverId, String profileId);

  /// Deletes a profile. When it was the active one, the fallback profile
  /// becomes active and the live torrent kind is handed over in the same
  /// transaction, but nothing on screen is reset. UI callers must go through
  /// `ProfileSwitcher.deleteProfile`.
  Future<ProfileDeleteOutcome> delete(String id, ProfileDeletion servers);

  /// One-shot reads of the same data the `watch*` streams carry: a query,
  /// not a subscription (nothing is left to cancel).
  Future<List<ConnectionProfile>> loadAll();

  /// See [watchActive].
  Future<ConnectionProfile> loadActive();

  /// See [watchServerCounts].
  Future<Map<String, int>> loadServerCounts();

  /// How many servers each profile holds, by profile id (profiles without a
  /// server are absent). Reads server rows only: no secret is touched.
  Stream<Map<String, int>> watchServerCounts();

  /// Like [delete], and also says whether the deleted profile was the active
  /// one at the moment it was deleted (decided inside the same transaction,
  /// so a concurrent switch cannot make it stale). `ProfileSwitcher` decides
  /// whether to hand over from this, never from an earlier read.
  Future<ProfileDeleteResult> deleteWithResult(
    String id,
    ProfileDeletion servers,
  );
}
