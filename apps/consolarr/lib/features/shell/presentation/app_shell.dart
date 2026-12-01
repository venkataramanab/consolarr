// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/servers/presentation/servers_routes.dart';
import 'package:consolarr/features/shell/application/shell_providers.dart';
import 'package:consolarr/features/shell/presentation/nav_drawer.dart';
import 'package:consolarr/features/shell/presentation/server_switcher_sheet.dart';
import 'package:consolarr/features/shell/presentation/shell_chrome.dart';
import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/navigation/app_section.dart';
import 'package:consolarr/src/providers.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';

/// Frame for all primary areas (NAV-01): content under a top bar whose menu
/// button opens the navigation drawer (NAV-03).
///
/// The shell has no bar of its own. A service that has one builds it in its
/// `ServiceShell`; Dashboard and Settings use the full height. Destinations
/// appear in the drawer only for configured services.
///
/// System back (NAV-04) takes the first of these steps that applies: an open
/// drawer, sheet or dialog closes (they are routes above the shell, so they
/// never reach this widget); a pushed page pops; a non-first section goes to
/// the service's first section; a service root goes to the dashboard; the
/// dashboard root exits. `PopScope.canPop` is true only for the last step and
/// is computed before the gesture starts, so the system's back-to-home
/// preview plays only there.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({
    required this.navigationShell,
    required this.destinations,
    super.key,
  });

  final StatefulNavigationShell navigationShell;

  /// The destinations of the router's branches, in branch order.
  final List<AppDestination> destinations;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  final FocusNode _menuFocus = FocusNode(debugLabel: 'menuButton');

  int? _trackedIndex;

  /// The profile epoch each branch last showed; a branch visited under a
  /// newer epoch is reset to its root, so no page of the old profile returns.
  final Map<int, int> _shownEpoch = {};

  void _trackBranch(int index) {
    if (_trackedIndex == index) return;
    _trackedIndex = index;
    final d = widget.destinations[index];
    // A service with sections reports each section from its own shell.
    if (d.sections.isNotEmpty) return;
    final screen = d.screen;
    if (screen != null) {
      ref
          .read(eventTrackerProvider)
          .track(ServersScreenViewedEvent(screen: screen));
    }
  }

  @override
  void dispose() {
    _menuFocus.dispose();
    super.dispose();
  }

  void _goTo(int index) {
    final shell = widget.navigationShell;
    final epoch = ref.read(profileEpochProvider);
    final stale = (_shownEpoch[index] ?? epoch) != epoch;
    shell.goBranch(
      index,
      initialLocation: index == shell.currentIndex || stale,
    );
  }

  void _openDrawer() {
    // Touch does not focus a button; focus it explicitly so the drawer hands
    // focus back here when it closes.
    _menuFocus.requestFocus();
    final servers = ref.read(uiServersProvider).value ?? const <ServerEntry>[];
    final l10n = context.l10n;
    final router = GoRouter.of(context);
    showGlassDrawer(
      context: context,
      label: l10n.shellDrawerLabel,
      closeLabel: l10n.shellDrawerClose,
      header: const NavDrawerHeader(),
      sections: buildNavDrawerSections(
        l10n: l10n,
        destinations: widget.destinations,
        servers: servers,
        currentIndex: widget.navigationShell.currentIndex,
        onSelect: (i) {
          if (mounted) _goTo(i);
        },
        onAddServer: () => router.push(ServersRoutes.newServer),
      ),
    );
  }

  void _onBack(GoRouter router, int current) {
    // A pushed page pops first.
    if (router.canPop()) {
      router.pop();
      return;
    }
    final sections = widget.destinations[current].sections;
    if (sections.length > 1) {
      final path = router.state.uri.path;
      if (sectionIndexForPath(sections, path) > 0) {
        router.go(sections.first.path);
        return;
      }
    }
    if (current != 0) widget.navigationShell.goBranch(0);
  }

  @override
  Widget build(BuildContext context) {
    final shell = widget.navigationShell;
    final current = shell.currentIndex;
    final epoch = ref.watch(profileEpochProvider);
    _shownEpoch[current] = epoch;
    final router = GoRouter.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _trackBranch(current));

    final switcherKinds = widget.destinations[current].effectiveSwitcherKinds;
    final chrome = ShellChrome(
      leading: IconButton(
        focusNode: _menuFocus,
        tooltip: context.l10n.shellMenuTooltip,
        icon: const Icon(Icons.menu),
        onPressed: _openDrawer,
      ),
      switcher: switcherKinds.isEmpty
          ? null
          : ServerSwitcherButton(
              kinds: switcherKinds,
              selectionKey: selectedKindKeyFor(widget.destinations[current].id),
            ),
      child: shell,
    );

    // Rebuilt on every navigation (a push, a pop, a section change), so
    // `canPop` is current before the next back gesture starts.
    return ListenableBuilder(
      listenable: router.routerDelegate,
      builder: (context, _) {
        final sections = widget.destinations[current].sections;
        final firstSection =
            sections.length < 2 ||
            sectionIndexForPath(sections, router.state.uri.path) == 0;
        return PopScope(
          // The page stack has not been built yet when the router notifies,
          // so a pushed page is also seen as the location leaving the root.
          canPop:
              current == 0 &&
              firstSection &&
              !router.canPop() &&
              router.state.uri.path == widget.destinations[0].route,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _onBack(router, current);
          },
          child: Scaffold(body: chrome),
        );
      },
    );
  }
}
