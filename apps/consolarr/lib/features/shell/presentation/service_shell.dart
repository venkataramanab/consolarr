// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/src/navigation/app_section.dart';
import 'package:consolarr/src/navigation/section_shells.dart';
import 'package:consolarr/src/providers.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';

/// A service's own frame: its content under a floating bottom bar.
///
/// The bar holds the service's sections (tabs) with an optional primary
/// action, or, for a single page, only action buttons (Torrents). Content gets
/// the bar's measured height through `MediaQuery.padding.bottom`, so screens
/// pad their scrollables without knowing about the bar. The bar floats above
/// content that is a nested shell of sections ([sectionShell]) or a plain page
/// ([child]).
///
/// Dashboard and Settings have no bar and no `ServiceShell`: they use the
/// full height.
class ServiceShell extends ConsumerStatefulWidget {
  const ServiceShell({
    required this.destination,
    required this.child,
    this.sectionShell,
    this.sectionShells,
    super.key,
  });

  final AppDestination destination;

  /// The nested shell of the service's sections; `null` for a single page.
  final StatefulNavigationShell? sectionShell;

  /// Where this service's nested shell is registered for the outer shell;
  /// `null` for a single page.
  final SectionShells? sectionShells;

  /// What fills the frame: the section shell, or the single page.
  final Widget child;

  @override
  ConsumerState<ServiceShell> createState() => _ServiceShellState();
}

class _ServiceShellState extends ConsumerState<ServiceShell> {
  final ValueNotifier<double> _barHeight = ValueNotifier<double>(72);

  int? _trackedSection;

  @override
  void initState() {
    super.initState();
    final shell = widget.sectionShell;
    if (shell != null) {
      widget.sectionShells?.attach(widget.destination.id, shell);
      // The outer shell reports the section a visit starts on; this reports
      // the changes after it.
      _trackedSection = shell.currentIndex;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The service is shown again (its branch of the outer shell was hidden):
    // a link may have brought it back at its root without a rebuild.
    if (TickerMode.valuesOf(context).enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _markRootFresh());
    }
  }

  @override
  void didUpdateWidget(ServiceShell old) {
    super.didUpdateWidget(old);
    final shell = widget.sectionShell;
    if (shell != null) {
      widget.sectionShells?.attach(widget.destination.id, shell);
    }
  }

  /// Clears the stale mark of whichever section shows its root path: the
  /// profile epoch keys its subtree, so at its root it holds nothing of an
  /// earlier profile, however the service was entered (drawer, link, a link
  /// to a later section). The mark would otherwise reset it a second time on
  /// the way back from another section, dropping a page pushed since.
  void _markRootFresh() {
    if (!mounted) return;
    final shell = widget.sectionShell;
    final sections = widget.destination.sections;
    if (shell == null || sections.isEmpty) return;
    final index = shell.currentIndex;
    if (index < 0 || index >= sections.length) return;
    final path = GoRouter.of(context).state.uri.path;
    if (path == sections[index].path) {
      widget.sectionShells?.markFresh(widget.destination.id, index);
    }
  }

  void _trackSection(int index) {
    if (_trackedSection == index) return;
    _trackedSection = index;
    final screen = widget.destination.sections[index].screen;
    if (screen != null) {
      ref
          .read(eventTrackerProvider)
          .track(ServersScreenViewedEvent(screen: screen));
    }
  }

  @override
  void dispose() {
    final shell = widget.sectionShell;
    if (shell != null) {
      widget.sectionShells?.detach(widget.destination.id, shell);
    }
    _barHeight.dispose();
    super.dispose();
  }

  /// The bar, or `null` when it has nothing to offer: the bar has no disabled
  /// state, so an action that cannot be used now is left out rather than shown
  /// as a button that does nothing.
  Widget? _bar(BuildContext context) {
    final l10n = context.l10n;
    final d = widget.destination;
    final label = d.barLabel?.call(l10n);
    FloatingNavAction? action(AppBarAction a, {bool primary = false}) =>
        a.enabled(ref)
        ? FloatingNavAction(
            icon: a.icon,
            label: a.label(l10n),
            primary: primary,
            onPressed: () => a.onPressed(context, ref),
          )
        : null;

    final shell = widget.sectionShell;
    if (d.sections.isNotEmpty && shell != null) {
      return FloatingNavBar(
        groupLabel: label,
        selectedIndex: shell.currentIndex,
        destinations: [
          for (final s in d.sections)
            FloatingNavDestination(
              icon: s.icon,
              selectedIcon: s.selectedIcon,
              label: s.label(l10n),
            ),
        ],
        primaryAction: d.primaryAction == null
            ? null
            : action(d.primaryAction!, primary: true),
        onSelected: (i) {
          final shells = widget.sectionShells;
          if (shells == null || !shells.goTo(d.id, i)) {
            shell.goBranch(i, initialLocation: i == shell.currentIndex);
          }
        },
      );
    }
    final actions = [
      for (final a in d.barActions) ?action(a),
      if (d.barActions.isEmpty && d.primaryAction != null)
        ?action(d.primaryAction!, primary: true),
    ];
    if (actions.isEmpty) return null;
    return FloatingNavBar.actions(groupLabel: label, actions: actions);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final shell = widget.sectionShell;
    if (shell != null && widget.destination.sections.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _trackSection(shell.currentIndex);
        _markRootFresh();
      });
    }
    if (shell != null) {
      ref.listen(profileEpochProvider, (_, _) {
        widget.sectionShells?.markAllStale(
          widget.destination.id,
          widget.destination.sections.length,
        );
        // The first section may be showing its root right now.
        WidgetsBinding.instance.addPostFrameCallback((_) => _markRootFresh());
      });
    }
    final bar = _bar(context);
    // The content keeps its place in the tree whether or not the bar shows,
    // so hiding the bar never drops its state.
    return Stack(
      children: [
        ValueListenableBuilder<double>(
          valueListenable: _barHeight,
          builder: (context, height, child) => MediaQuery(
            data: bar == null
                ? media
                : media.copyWith(
                    padding: media.padding.copyWith(
                      bottom:
                          media.padding.bottom + height + ConsolarrSpacing.md,
                    ),
                  ),
            child: child!,
          ),
          child: widget.child,
        ),
        if (bar != null)
          PositionedDirectional(
            start: 0,
            end: 0,
            bottom: media.padding.bottom,
            child: MeasuredBarHeight(height: _barHeight, child: bar),
          ),
      ],
    );
  }
}
