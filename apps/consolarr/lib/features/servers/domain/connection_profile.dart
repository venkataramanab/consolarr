// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/foundation.dart';

/// The id of the built-in profile every install has. Its stored name is empty;
/// the UI shows the localized "Default".
const defaultProfileId = 'default';

/// The longest profile name, in characters.
const maxProfileNameLength = 40;

/// A named group of servers (SRV-16). A server belongs to exactly one profile.
/// The [name] is user text: it is never logged or reported. Identity is [id];
/// names may repeat.
@immutable
class ConnectionProfile {
  const ConnectionProfile({
    required this.id,
    required this.name,
    required this.sortOrder,
  });

  final String id;

  /// Empty for the built-in profile until the user renames it.
  final String name;
  final int sortOrder;

  bool get isBuiltIn => id == defaultProfileId;

  @override
  bool operator ==(Object other) =>
      other is ConnectionProfile &&
      other.id == id &&
      other.name == name &&
      other.sortOrder == sortOrder;

  @override
  int get hashCode => Object.hash(id, name, sortOrder);

  /// Never includes the name.
  @override
  String toString() => 'ConnectionProfile($id)';
}

/// Why a profile name was refused.
enum ProfileNameProblem { empty, tooLong, controlCharacter }

/// The result of checking a name: the trimmed name, or the problem.
typedef ProfileNameCheck = ({String? name, ProfileNameProblem? problem});

/// Names are trimmed, 1 to [maxProfileNameLength] characters and contain no
/// control characters (C0, C1, line and paragraph separators, bidirectional
/// formatting). Duplicates are fine: ids are the identity.
ProfileNameCheck checkProfileName(String raw) {
  final name = raw.trim();
  if (name.isEmpty) return (name: null, problem: ProfileNameProblem.empty);
  final runes = name.runes.toList();
  if (runes.any(_isControl)) {
    return (name: null, problem: ProfileNameProblem.controlCharacter);
  }
  if (runes.length > maxProfileNameLength) {
    return (name: null, problem: ProfileNameProblem.tooLong);
  }
  return (name: name, problem: null);
}

bool _isControl(int r) =>
    r < 0x20 ||
    (r >= 0x7f && r <= 0x9f) ||
    // Invisible and bidirectional characters: a name made only of these would
    // look empty, and they can reorder or hide the text around them.
    r == 0x061c ||
    r == 0x180e ||
    (r >= 0x200b && r <= 0x200f) ||
    r == 0x2028 ||
    r == 0x2029 ||
    (r >= 0x202a && r <= 0x202e) ||
    (r >= 0x2060 && r <= 0x2064) ||
    (r >= 0x2066 && r <= 0x2069) ||
    r == 0xfeff;

/// What happens to the servers of a profile that is deleted.
sealed class ProfileDeletion {
  const ProfileDeletion();
}

/// Delete the servers too, through `ServerRepository.delete` for each, so
/// their secrets, pins, markers, caches and state go the usual way.
class DeleteServers extends ProfileDeletion {
  const DeleteServers();
}

/// Keep the servers (same ids, so pins and secrets follow) in [profileId].
class MoveServersTo extends ProfileDeletion {
  const MoveServersTo(this.profileId);
  final String profileId;
}

/// How a delete ended.
enum ProfileDeleteOutcome {
  deleted,

  /// At least one profile always exists.
  lastProfile,

  /// No such profile.
  unknownProfile,

  /// [MoveServersTo] named the deleted profile or one that does not exist.
  invalidTarget,

  /// The app is locked: a delete is refused, never deferred. Nothing changed.
  /// Only `ProfileSwitcher.deleteProfile` returns this; the repository does
  /// not know about the lock.
  locked,

  /// The switcher was disposed before the delete could run (or while it was
  /// reading): nothing changed. Only `ProfileSwitcher.deleteProfile` returns
  /// this.
  cancelled,
}

/// How a delete ended, with what only the delete itself can know.
@immutable
class ProfileDeleteResult {
  const ProfileDeleteResult(this.outcome, {this.wasActive = false});

  final ProfileDeleteOutcome outcome;

  /// The deleted profile was the active one **at the moment it was deleted**,
  /// read inside the same transaction. `false` for a refused delete.
  final bool wasActive;

  @override
  bool operator ==(Object other) =>
      other is ProfileDeleteResult &&
      other.outcome == outcome &&
      other.wasActive == wasActive;

  @override
  int get hashCode => Object.hash(outcome, wasActive);
}

/// Which profile the app opens on launch.
sealed class ProfileStartupMode {
  const ProfileStartupMode();
}

/// The profile that was active when the app was last used (the default).
class LastUsedProfile extends ProfileStartupMode {
  const LastUsedProfile();

  @override
  bool operator ==(Object other) => other is LastUsedProfile;

  @override
  int get hashCode => 0;
}

/// Always this profile.
class FixedProfile extends ProfileStartupMode {
  const FixedProfile(this.profileId);
  final String profileId;

  @override
  bool operator ==(Object other) =>
      other is FixedProfile && other.profileId == profileId;

  @override
  int get hashCode => profileId.hashCode;
}
