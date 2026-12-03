// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/application/profile_switcher.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/data/drift_connection_profile_repository.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/domain/connection_profile_repository.dart';
import 'package:consolarr/src/providers.dart';
import 'package:consolarr/src/router.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Connection profiles (SRV-16). Lazy: nothing opens before first use.
final connectionProfileRepositoryProvider =
    Provider<ConnectionProfileRepository>(
      (ref) => DriftConnectionProfileRepository(
        db: ref.watch(databaseProvider),
        servers: ref.watch(serverRepositoryProvider),
      ),
    );

/// Every profile, in the user's order.
final profilesProvider = StreamProvider<List<ConnectionProfile>>(
  (ref) => ref.watch(connectionProfileRepositoryProvider).watchAll(),
);

/// The active profile. A missing or dangling stored id reads as the first
/// profile (never "all servers").
final activeProfileProvider = StreamProvider<ConnectionProfile>(
  (ref) => ref.watch(connectionProfileRepositoryProvider).watchActive(),
);

/// Which profile the app opens with at launch (B4 honours it at cold start).
final profileStartupModeProvider = StreamProvider<ProfileStartupMode>(
  (ref) => ref.watch(connectionProfileRepositoryProvider).watchStartupMode(),
);

/// How many servers each profile holds, by profile id. Row counts only: no
/// secret is read.
final profileServerCountsProvider = StreamProvider<Map<String, int>>(
  (ref) => ref.watch(connectionProfileRepositoryProvider).watchServerCounts(),
);

/// Counts profile switches in this app session. A shell branch remembers the
/// epoch it last showed; on a visit with a newer one it resets to its root, so
/// no screen of the old profile is brought back. In memory only.
class ProfileEpoch extends Notifier<int> {
  @override
  int build() => 0;

  /// Called by `ProfileSwitcher` once per completed switch.
  void bump() => state++;
}

final profileEpochProvider = NotifierProvider<ProfileEpoch, int>(
  ProfileEpoch.new,
);

/// How a switch returns to the dashboard root. The default goes through the
/// app router; the navigation work replaces it behind this seam.
final profileNavigatorProvider = Provider<ProfileNavigator>(
  (ref) => _RouterNavigator(ref),
);

class _RouterNavigator implements ProfileNavigator {
  _RouterNavigator(this._ref);

  final Ref _ref;

  @override
  void goToRoot() => _ref.read(routerProvider).go(AppRoutes.home);
}

/// The image cache a switch clears (decoded and live images). A seam for
/// tests; read only when a switch happens.
final profileImageCacheProvider = Provider<ImageCache>(
  (ref) => PaintingBinding.instance.imageCache,
);

/// Switches the active profile. Call `switchTo` from the profile manager and
/// the drawer.
final profileSwitcherProvider = Provider<ProfileSwitcher>(
  (ref) => ProfileSwitcher(ref),
);
