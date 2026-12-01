// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/src/navigation/app_destination.dart';
import 'package:consolarr/src/navigation/app_section.dart';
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
    super.key,
  });

  final AppDestination destination;

  /// The nested shell of the service's sections; `null` for a single page.
  final StatefulNavigationShell? sectionShell;

  /// What fills the frame: the section shell, or the single page.
  final Widget child;

  @override
  ConsumerState<ServiceShell> createState() => _ServiceShellState();
}

class _ServiceShellState extends ConsumerState<ServiceShell> {
  final ValueNotifier<double> _barHeight = ValueNotifier<double>(72);

  int? _trackedSection;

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
    _barHeight.dispose();
    super.dispose();
  }

  Widget _bar(BuildContext context) {
    final l10n = context.l10n;
    final d = widget.destination;
    final label = d.barLabel?.call(l10n);
    FloatingNavAction action(AppBarAction a, {bool primary = false}) {
      final enabled = a.enabled(ref);
      return FloatingNavAction(
        icon: a.icon,
        label: a.label(l10n),
        primary: primary,
        // The bar has no disabled state: an action that cannot be used now
        // does nothing.
        onPressed: enabled ? () => a.onPressed(context, ref) : () {},
      );
    }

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
        onSelected: (i) =>
            shell.goBranch(i, initialLocation: i == shell.currentIndex),
      );
    }
    return FloatingNavBar.actions(
      groupLabel: label,
      actions: [
        for (final a in d.barActions) action(a),
        if (d.barActions.isEmpty && d.primaryAction != null)
          action(d.primaryAction!, primary: true),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final shell = widget.sectionShell;
    if (shell != null && widget.destination.sections.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _trackSection(shell.currentIndex),
      );
    }
    return Stack(
      children: [
        ValueListenableBuilder<double>(
          valueListenable: _barHeight,
          builder: (context, height, child) => MediaQuery(
            data: media.copyWith(
              padding: media.padding.copyWith(
                bottom: media.padding.bottom + height + ConsolarrSpacing.md,
              ),
            ),
            child: child!,
          ),
          child: widget.child,
        ),
        PositionedDirectional(
          start: 0,
          end: 0,
          bottom: media.padding.bottom,
          child: MeasuredBarHeight(height: _barHeight, child: _bar(context)),
        ),
      ],
    );
  }
}
