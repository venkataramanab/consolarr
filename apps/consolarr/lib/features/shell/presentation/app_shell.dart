// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/servers/presentation/servers_routes.dart';
import 'package:consolarr/features/settings/application/lock_controller.dart';
import 'package:consolarr/features/shell/application/shell_providers.dart';
import 'package:consolarr/features/shell/presentation/nav_drawer.dart';
import 'package:consolarr/features/shell/presentation/server_switcher_sheet.dart';
import 'package:consolarr/features/shell/presentation/shell_chrome.dart';
import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/navigation/app_section.dart';
import 'package:consolarr/src/navigation/section_shells.dart';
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
    required this.sectionShells,
    super.key,
  });

  final StatefulNavigationShell navigationShell;

  /// The destinations of the router's branches, in branch order.
  final List<AppDestination> destinations;

  /// The nested shells of the services with sections, for back and for
  /// reporting the section a visit starts on.
  final SectionShells sectionShells;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  final FocusNode _menuFocus = FocusNode(debugLabel: 'menuButton');

  int? _trackedIndex;

  /// The menu button, built once: `ShellChrome` compares it by identity, so a
  /// new one on every build would rebuild every screen under the shell on each
  /// navigation.
  late final Widget _menu = _MenuButton(
    focusNode: _menuFocus,
    onPressed: _openDrawer,
  );

  /// The server switcher for the destination at [_switcherIndex], rebuilt
  /// only when the destination changes, for the same reason.
  Widget? _switcher;
  int? _switcherIndex;

  bool _drawerOpen = false;

  /// The drawer's own route, captured from inside it, so closing it removes
  /// exactly that route and never whatever else is on top of the navigator.
  Route<Object?>? _drawerRoute;

  /// A close was asked before the drawer's route was known.
  bool _closePending = false;

  /// The profile epoch each branch last showed; a branch visited under a
  /// newer epoch is reset to its root, so no page of the old profile returns.
  final Map<int, int> _shownEpoch = {};

  void _trackBranch(int index) {
    if (_trackedIndex == index) return;
    _trackedIndex = index;
    final d = widget.destinations[index];
    // A service with sections reports the section it opens on (it may be any
    // section, for a link); its own shell reports the changes after that.
    final sectionIndex = d.sections.isEmpty
        ? null
        : widget.sectionShells.currentIndex(d.id) ?? 0;
    final screen = sectionIndex == null
        ? d.screen
        : d.sections[sectionIndex].screen;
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
    final reset = index == shell.currentIndex || stale;
    shell.goBranch(index, initialLocation: reset);
    // The reset shows the service's first section at its root: that section
    // holds nothing of an earlier profile now. Its mark would otherwise
    // reset it a second time when the user returns to it from another
    // section, dropping a page pushed since.
    if (reset) widget.sectionShells.markFresh(widget.destinations[index].id, 0);
  }

  void _openDrawer() {
    // Touch does not focus a button; focus it explicitly so the drawer hands
    // focus back here when it closes.
    _menuFocus.requestFocus();
    // The list as last known: while it loads or after a failed read the
    // drawer keeps what it had, and never offers "Add server" as if nothing
    // were configured.
    final async = ref.read(uiServersProvider);
    final servers = async.hasValue ? async.requireValue : const <ServerEntry>[];
    final serversKnown = !async.isLoading && !async.hasError;
    final l10n = context.l10n;
    final router = GoRouter.of(context);
    _drawerOpen = true;
    final shown = showGlassDrawer(
      context: context,
      label: l10n.shellDrawerLabel,
      closeLabel: l10n.shellDrawerClose,
      header: _DrawerRouteProbe(
        onRoute: (route) => _drawerRoute = route,
        child: const NavDrawerHeader(),
      ),
      footer: const NavDrawerProfileFooter(),
      sections: buildNavDrawerSections(
        l10n: l10n,
        destinations: widget.destinations,
        servers: servers,
        serversKnown: serversKnown,
        currentIndex: widget.navigationShell.currentIndex,
        onSelect: (i) {
          if (mounted) _goTo(i);
        },
        onAddServer: () => router.push(ServersRoutes.newServer),
      ),
    );
    unawaited(
      shown.whenComplete(() {
        _drawerOpen = false;
        _drawerRoute = null;
      }),
    );
  }

  /// The lock hides the app but keeps its routes, so a drawer left open would
  /// still be open after unlock: close it when the lock comes on.
  void _closeDrawer() {
    if (!_drawerOpen) return;
    final route = _drawerRoute;
    if (route == null) {
      // The drawer is pushed but not built yet, so its route is not known:
      // close it once the frame has built it.
      if (_closePending) return;
      _closePending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _closePending = false;
        // Unlocked again in the meantime: the drawer is the user's now.
        if (mounted && ref.read(appLockedProvider)) _closeDrawer();
      });
      return;
    }
    _drawerOpen = false;
    _drawerRoute = null;
    // Not `pop()`: another route may sit above the drawer by now.
    if (route.isActive) route.navigator?.removeRoute(route);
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
        // Keeps the first section's own page stack.
        if (!widget.sectionShells.goTo(widget.destinations[current].id, 0)) {
          router.go(sections.first.path);
        }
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
    ref.listen(appLockedProvider, (_, locked) {
      if (locked) _closeDrawer();
    });
    _shownEpoch[current] = epoch;
    final router = GoRouter.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _trackBranch(current));

    final switcherKinds = widget.destinations[current].effectiveSwitcherKinds;
    if (_switcherIndex != current) {
      _switcherIndex = current;
      _switcher = switcherKinds.isEmpty
          ? null
          : ServerSwitcherButton(
              kinds: switcherKinds,
              selectionKey: selectedKindKeyFor(widget.destinations[current].id),
            );
    }
    final chrome = ShellChrome(
      leading: _menu,
      switcher: _switcher,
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

/// The menu button that opens the drawer.
class _MenuButton extends StatelessWidget {
  const _MenuButton({required this.focusNode, required this.onPressed});

  final FocusNode focusNode;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    focusNode: focusNode,
    tooltip: context.l10n.shellMenuTooltip,
    icon: const Icon(Icons.menu),
    onPressed: onPressed,
  );
}

/// Reports the route of the drawer it is built in, once it is mounted.
class _DrawerRouteProbe extends StatefulWidget {
  const _DrawerRouteProbe({required this.onRoute, required this.child});

  final void Function(Route<Object?> route) onRoute;
  final Widget child;

  @override
  State<_DrawerRouteProbe> createState() => _DrawerRouteProbeState();
}

class _DrawerRouteProbeState extends State<_DrawerRouteProbe> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) widget.onRoute(route);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
