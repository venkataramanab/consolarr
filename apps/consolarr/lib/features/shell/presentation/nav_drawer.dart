// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/servers/presentation/profile_widgets.dart';
import 'package:consolarr/features/settings/settings_paths.dart';
import 'package:consolarr/features/shell/presentation/profile_sheet.dart';
import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/navigation/app_section.dart';
import 'package:consolarr/src/navigation/destinations.dart';
import 'package:consolarr/src/router.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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

/// The drawer footer, always shown (even with one profile): the current
/// profile's name, bidirectionally isolated and cut with an ellipsis, which
/// opens the profile sheet, and a "Manage profiles" entry (SRV-16, NAV-01).
///
/// The name is display text only: it is never logged or sent anywhere. It is
/// read from the database, which is only reachable once the drawer is open
/// (after the first frame, and never while the app is locked: the lock closes
/// the drawer).
class NavDrawerProfileFooter extends ConsumerWidget {
  const NavDrawerProfileFooter({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final active = ref.watch(activeProfileProvider);
    // The drawer's own route, found while it is certain to be this one. Not
    // `pop()`: whatever sits on top of the navigator by the time the footer
    // closes the drawer (a switch is asynchronous) is not the drawer.
    final drawerRoute = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    void closeDrawer() {
      if (drawerRoute == null || !drawerRoute.isActive) return;
      // On top: pop, so the drawer slides out. Under another route (the
      // profile sheet): only that route may go, so remove it.
      if (drawerRoute.isCurrent) {
        navigator.pop();
      } else {
        navigator.removeRoute(drawerRoute);
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (active.hasValue)
          _FooterRow(
            icon: Icons.account_circle_outlined,
            trailing: Icons.unfold_more,
            label: profileTitle(l10n, active.requireValue),
            semanticLabel: l10n.shellProfileFooterLabel(
              profileNameArg(l10n, active.requireValue),
            ),
            hint: l10n.shellProfileFooterHint,
            onTap: () =>
                showProfileSheet(context, ref, closeDrawer: closeDrawer),
          )
        else if (active.isLoading)
          const Padding(
            padding: EdgeInsets.all(ConsolarrSpacing.sm),
            child: SkeletonBox(height: 32),
          ),
        _FooterRow(
          icon: Icons.manage_accounts_outlined,
          label: l10n.shellProfileManage,
          onTap: () {
            final router = ref.read(routerProvider);
            closeDrawer();
            router.go(SettingsPaths.profiles);
          },
        ),
      ],
    );
  }
}

class _FooterRow extends StatelessWidget {
  const _FooterRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.trailing,
    this.semanticLabel,
    this.hint,
  });

  final IconData icon;
  final IconData? trailing;
  final String label;
  final String? semanticLabel;
  final String? hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final roles = context.roles;
    return Semantics(
      button: true,
      label: semanticLabel ?? label,
      hint: hint,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(ConsolarrSpacing.md),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: TouchTargets.of(context).minimum,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ConsolarrSpacing.md,
              vertical: ConsolarrSpacing.sm,
            ),
            child: Row(
              children: [
                Icon(icon, color: roles.textSecondary),
                const SizedBox(width: ConsolarrSpacing.md),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: ConsolarrSpacing.sm),
                  Icon(trailing, color: roles.textSecondary),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
