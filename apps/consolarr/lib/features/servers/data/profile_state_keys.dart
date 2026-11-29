// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:core/core.dart';

/// The `AppStateRows` keys that hold connection-profile state. Values are
/// profile ids, server ids or kind names; none is a secret.
abstract final class ProfileStateKeys {
  /// The id of the active profile.
  static const active = 'profiles.active';

  /// `last` (reopen the profile used last) or a profile id.
  static const startup = 'profiles.startup';

  /// The value of [startup] that means "the profile used last".
  static const startupLast = 'last';

  /// Prefix of every profile-scoped key (`profile.<id>.…`).
  static const prefix = 'profile.';

  /// The active server of [kind] inside the profile [profileId].
  static String activeServer(String profileId, ServiceKind kind) =>
      '$prefix$profileId.active.${kind.name}';

  /// The kind the switcher of [destinationId] chose inside [profileId].
  static String selectedKind(String profileId, String destinationId) =>
      '$prefix$profileId.$destinationId.selected_kind';

  /// The key of the pre-profile build for the active server of [kind]. Kept
  /// through 0.2.x, read only by the slot 7 migration.
  static String legacyActive(ServiceKind kind) => 'active/${kind.name}';
}
