// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/torrents/application/torrent_client_registry.dart';
import 'package:consolarr/features/torrents/application/torrents_providers.dart';
import 'package:consolarr/features/torrents/data/torrents_prefs.dart';
import 'package:consolarr/features/torrents/presentation/add_torrent_sheet.dart';
import 'package:consolarr/features/torrents/presentation/speed_limits_sheet.dart';
import 'package:consolarr/features/torrents/presentation/torrent_list_screen.dart';
import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/navigation/app_section.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';

/// Route of the torrent list.
const torrentsRoute = '/torrents';

/// Whether a loaded, reachable torrent list is shown: only then do the bar's
/// actions have something to act on (the same rule as the top bar's menu).
///
/// Selects the bool, so a poll that leaves it unchanged rebuilds nothing.
bool _torrentsActionable(WidgetRef ref) =>
    ref.watch(torrentListProvider.select(_isActionable));

bool _isActionable(AsyncValue<TorrentListState> async) {
  if (async.isLoading || async.hasError) return false;
  final value = async.value;
  return value is TorrentsData && !value.offline;
}

/// Torrents tab: offered once a torrent client server of any kind exists. The
/// kinds, and the kinds the switcher lists, are exactly the registered clients
/// ([torrentClientFactories]); a new client needs no change here.
final torrentsDestination = AppDestination(
  id: TorrentsPrefs.destinationId,
  route: torrentsRoute,
  icon: Icons.download_outlined,
  selectedIcon: Icons.download,
  label: (l10n) => l10n.navTorrents,
  kinds: torrentClientFactories.keys.toSet(),
  screen: ScreenName.torrentList,
  // Every torrent client's servers are listed together in the switcher.
  switcherKinds: torrentClientFactories.keys.toSet(),
  builder: (context, state) => const TorrentListScreen(),
  // Buttons, not sections: Limits and Add. Search, sort and bulk actions stay
  // in the top bar's menu.
  barLabel: (l10n) => l10n.shellTorrentBarLabel,
  barActions: [
    AppBarAction(
      id: 'limits',
      icon: Icons.speed_outlined,
      label: (l10n) => l10n.shellActionLimits,
      onPressed: (context, ref) => showSpeedLimitsSheet(context),
      enabled: _torrentsActionable,
    ),
    AppBarAction(
      id: 'add',
      icon: Icons.add,
      label: (l10n) => l10n.shellActionAdd,
      onPressed: (context, ref) => showAddTorrentSheet(context),
      enabled: _torrentsActionable,
    ),
  ],
);
