// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/navigation/app_section.dart';
import 'package:consolarr/src/navigation/destinations.dart';
import 'package:design_system/design_system.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

/// The index of the destination the drawer marks as the current one: the
/// destination itself, or its `drawerParentId` destination when it has no
/// entry of its own (Servers marks Settings). `-1` when none is listed.
int drawerSelectedIndex(List<AppDestination> destinations, int currentIndex) {
  final current = destinations[currentIndex];
  if (current.drawerPlacement != DrawerPlacement.hidden) return currentIndex;
  final parent = current.drawerParentId;
  return parent == null ? -1 : destinations.indexWhere((d) => d.id == parent);
}

/// The groups of the navigation drawer: the main destinations (Dashboard and
/// the configured services), the "Add server" entry when no server is
/// configured, and last the footer destinations (Settings).
///
/// [serversKnown] is false while the server list is loading for the first
/// time or could not be read: "Add server" is then withheld, because the empty
/// [servers] does not mean none is configured.
///
/// Only the current destination is selected. [onSelect] gets an index into
/// [destinations]; [onAddServer] runs for the "Add server" entry.
List<NavDrawerSection> buildNavDrawerSections({
  required AppLocalizations l10n,
  required List<ServerEntry> servers,
  required int currentIndex,
  required ValueChanged<int> onSelect,
  required VoidCallback onAddServer,
  bool serversKnown = true,
  List<AppDestination>? destinations,
}) {
  final all = destinations ?? appDestinations;
  final selected = drawerSelectedIndex(all, currentIndex);
  // Reuses the bar's visibility rule: configured services, plus the open one.
  final visible = visibleDestinationIndices(
    servers,
    currentIndex: selected < 0 ? currentIndex : selected,
    destinations: all,
  );

  NavDrawerItem item(int i) => NavDrawerItem(
    icon: all[i].icon,
    selectedIcon: all[i].selectedIcon,
    label: all[i].label(l10n),
    selected: i == selected,
    onTap: () => onSelect(i),
  );

  final main = [
    for (final i in visible)
      if (all[i].drawerPlacement == DrawerPlacement.main) item(i),
  ];
  final footer = [
    for (final i in visible)
      if (all[i].drawerPlacement == DrawerPlacement.footer) item(i),
  ];
  return [
    NavDrawerSection(
      items: [
        ...main,
        if (servers.isEmpty && serversKnown)
          NavDrawerItem(
            icon: Icons.add,
            selectedIcon: Icons.add,
            label: l10n.shellDrawerAddServer,
            onTap: onAddServer,
          ),
      ],
    ),
    if (footer.isNotEmpty) NavDrawerSection(items: footer),
  ];
}

/// The drawer header: the app name.
class NavDrawerHeader extends StatelessWidget {
  const NavDrawerHeader({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(ConsolarrSpacing.lg),
    child: Semantics(
      header: true,
      child: Text(
        context.l10n.appTitle,
        style: Theme.of(context).textTheme.titleLarge,
      ),
    ),
  );
}
