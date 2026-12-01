// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:design_system/src/blur_levels.dart';
import 'package:design_system/src/effects.dart';
import 'package:design_system/src/glass_sheet.dart' show glassSheetTint;
import 'package:design_system/src/motion.dart';
import 'package:design_system/src/radii.dart';
import 'package:design_system/src/roles_context.dart';
import 'package:design_system/src/spacing.dart';
import 'package:design_system/src/touch_targets.dart';
import 'package:design_system/src/type_scale.dart';
import 'package:material_ui/material_ui.dart';

/// Widest a drawer gets, in dp.
const double glassDrawerMaxWidth = 320;

/// The strip of the page that stays uncovered beside a drawer, in dp: the
/// barrier a tap on dismisses it.
const double glassDrawerBarrierGap = 56;

/// One destination row of a [GlassDrawer].
///
/// Tapping it closes the drawer first and then calls [onTap], so the
/// navigation runs on the revealed screen.
@immutable
class NavDrawerItem {
  const NavDrawerItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.badge,
    this.semanticsHint,
  });

  final IconData icon;

  /// Shown instead of [icon] while [selected].
  final IconData selectedIcon;

  /// Localized label; it wraps rather than being cut.
  final String label;

  /// Whether this is the current destination. Shown by the filled icon, an
  /// outlined indicator and a bold label (never colour alone) and announced
  /// as selected. At most one item of a drawer is selected.
  final bool selected;

  /// Optional trailing widget (for example a count or a dot).
  final Widget? badge;

  /// Optional localized extra description (for example "2 alerts").
  final String? semanticsHint;

  final VoidCallback onTap;
}

/// A group of [NavDrawerItem]s, optionally under a [title].
@immutable
class NavDrawerSection {
  const NavDrawerSection({required this.items, this.title});

  /// Localized heading, announced as a header. Null for an untitled group.
  final String? title;
  final List<NavDrawerItem> items;
}

/// Opens a [GlassDrawer] from the start edge of the screen (left in LTR,
/// right in RTL) on the **root** navigator, so it sits above the shell and
/// its bars and below anything the app puts over the navigator (such as a
/// lock screen).
///
/// It is a route: the barrier (a tap on the uncovered strip dismisses it),
/// the focus scope, the Escape key, the route semantics and the system back
/// all work as for a dialog. There is deliberately no edge swipe: Android's
/// back gesture owns both screen edges, so the menu button is the only entry.
///
/// Focus moves into the drawer (to the selected item) and returns to what
/// had it, normally the menu button, when the drawer closes.
///
/// * [label] names the drawer for screen readers (for example "Main menu").
/// * [closeLabel] names the barrier's dismiss action.
/// * [header] and [footer] are optional app slots; the footer stays pinned at
///   the bottom while the sections scroll.
///
/// Under reduced transparency the surface is solid. Under reduced motion the
/// drawer fades in place instead of sliding.
Future<void> showGlassDrawer({
  required BuildContext context,
  required String label,
  required String closeLabel,
  required List<NavDrawerSection> sections,
  Widget? header,
  Widget? footer,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  final animate = ConsolarrEffects.of(context).animate;
  final opener = FocusManager.instance.primaryFocus;
  final rtl = Directionality.of(context) == TextDirection.rtl;
  final route = RawDialogRoute<NavDrawerItem>(
    barrierDismissible: true,
    barrierLabel: closeLabel,
    barrierColor: context.roles.scrim,
    transitionDuration: animate
        ? ConsolarrMotion.standard
        : ConsolarrMotion.fast,
    // The drawer animates itself, inside its own alignment: the route would
    // otherwise move the whole screen-sized page.
    transitionBuilder: (context, animation, secondary, child) => child,
    pageBuilder: (context, animation, secondary) => themes.wrap(
      _DrawerRouteScope(
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: _DrawerTransition(
            animation: animation,
            slide: animate,
            rtl: rtl,
            child: GlassDrawer(
              label: label,
              sections: sections,
              header: header,
              footer: footer,
            ),
          ),
        ),
      ),
    ),
  );
  // A row pops the route with itself as the result: the future completes
  // only when the drawer really closed (a vetoed pop leaves it open and runs
  // nothing), and the row's callback then runs on the revealed screen.
  return navigator.push<NavDrawerItem>(route).then((item) {
    // Hand focus back to the menu button (or whatever opened the drawer).
    if (opener != null &&
        opener.context != null &&
        opener.canRequestFocus &&
        opener.context!.mounted) {
      opener.requestFocus();
    }
    item?.onTap();
  });
}

/// Marks the subtree of the drawer route [showGlassDrawer] pushes. Only
/// there may a row close the drawer: a [GlassDrawer] placed on a page of its
/// own must never pop that page.
class _DrawerRouteScope extends InheritedWidget {
  const _DrawerRouteScope({required super.child});

  static bool of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_DrawerRouteScope>() != null;

  @override
  bool updateShouldNotify(_DrawerRouteScope oldWidget) => false;
}

class _DrawerTransition extends StatelessWidget {
  const _DrawerTransition({
    required this.animation,
    required this.slide,
    required this.rtl,
    required this.child,
  });

  final Animation<double> animation;

  /// Slide in from the start edge; otherwise (reduced motion) just fade.
  final bool slide;
  final bool rtl;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final curved = animation.drive(
      CurveTween(curve: ConsolarrMotion.standardCurve),
    );
    if (!slide) return FadeTransition(opacity: curved, child: child);
    return SlideTransition(
      position: curved.drive(
        Tween<Offset>(begin: Offset(rtl ? 1 : -1, 0), end: Offset.zero),
      ),
      child: child,
    );
  }
}

/// The drawer surface used by [showGlassDrawer]; exposed so tests and
/// previews can render it without a route. Place it at the start of its
/// parent (for example in an `Align`); it takes the smaller of 320dp and the
/// parent's width minus 56dp, and the parent's height.
class GlassDrawer extends StatelessWidget {
  const GlassDrawer({
    required this.label,
    required this.sections,
    this.header,
    this.footer,
    super.key,
  });

  /// Names the drawer for screen readers.
  final String label;
  final List<NavDrawerSection> sections;

  /// Optional content above the sections (for example the app name).
  final Widget? header;

  /// Optional content pinned below the sections (for example the profile).
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    assert(
      sections.fold<int>(
            0,
            (n, s) => n + s.items.where((i) => i.selected).length,
          ) <=
          1,
      'at most one NavDrawerItem may be selected',
    );
    final roles = context.roles;
    final glass = ConsolarrEffects.of(context).useGlass;
    const radius = BorderRadiusDirectional.horizontal(
      end: Radius.circular(ConsolarrRadii.lg),
    );
    final borderRadius = radius.resolve(Directionality.of(context));

    // The item that takes focus when the drawer opens.
    var focusSection = -1;
    var focusItem = -1;
    for (var s = 0; s < sections.length && focusSection < 0; s++) {
      for (var i = 0; i < sections[s].items.length; i++) {
        if (sections[s].items[i].selected) {
          focusSection = s;
          focusItem = i;
          break;
        }
      }
    }
    if (focusSection < 0) {
      focusSection = sections.indexWhere((s) => s.items.isNotEmpty);
      focusItem = 0;
    }

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null) header!,
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: ConsolarrSpacing.sm,
              vertical: ConsolarrSpacing.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var s = 0; s < sections.length; s++) ...[
                  if (s > 0) const SizedBox(height: ConsolarrSpacing.md),
                  if (sections[s].title != null)
                    _SectionTitle(title: sections[s].title!),
                  for (var i = 0; i < sections[s].items.length; i++)
                    _DrawerItem(
                      item: sections[s].items[i],
                      autofocus: s == focusSection && i == focusItem,
                    ),
                ],
              ],
            ),
          ),
        ),
        if (footer != null) ...[
          Divider(height: 1, thickness: 1, color: roles.track),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ConsolarrSpacing.sm,
              vertical: ConsolarrSpacing.sm,
            ),
            child: footer,
          ),
        ],
      ],
    );

    Widget surface(Widget child) {
      if (!glass) {
        return DecoratedBox(
          decoration: BoxDecoration(
            color: roles.raised,
            borderRadius: borderRadius,
            border: Border.all(color: roles.track),
          ),
          child: ClipRRect(borderRadius: borderRadius, child: child),
        );
      }
      return ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: ConsolarrBlur.medium,
            sigmaY: ConsolarrBlur.medium,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              // Drawers carry text like a sheet: the stronger tint keeps
              // 4.5:1 over the worst-case backdrop.
              color: glassSheetTint(roles),
              borderRadius: borderRadius,
              border: Border.all(color: roles.track.withValues(alpha: 0.6)),
            ),
            child: child,
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(
          glassDrawerMaxWidth,
          constraints.maxWidth - glassDrawerBarrierGap,
        );
        // Escape and system back are the drawer route's (a dialog's dismiss
        // action); the surface binds no key of its own, so on a page of its
        // own it cannot pop that page.
        return FocusTraversalGroup(
          child: Semantics(
            scopesRoute: true,
            namesRoute: true,
            explicitChildNodes: true,
            label: label,
            child: SizedBox(
              width: width,
              height: constraints.hasBoundedHeight
                  ? constraints.maxHeight
                  : null,
              // Rows draw their ink on this, whatever the route supplies.
              child: Material(
                type: MaterialType.transparency,
                child: surface(SafeArea(child: body)),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
          ConsolarrSpacing.md,
          ConsolarrSpacing.sm,
          ConsolarrSpacing.md,
          ConsolarrSpacing.xs,
        ),
        child: Text(
          title,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: context.roles.textSecondary,
            fontWeight: ConsolarrTypeScale.bold,
          ),
        ),
      ),
    );
  }
}

class _DrawerItem extends StatelessWidget {
  const _DrawerItem({required this.item, required this.autofocus});

  final NavDrawerItem item;
  final bool autofocus;

  Future<void> _tap(BuildContext context) async {
    if (!_DrawerRouteScope.of(context)) {
      // Standalone surface: there is no drawer route to close.
      item.onTap();
      return;
    }
    // The route runs the callback once it has closed (see showGlassDrawer).
    await Navigator.of(context).maybePop(item);
  }

  @override
  Widget build(BuildContext context) {
    final roles = context.roles;
    final selected = item.selected;
    const radius = ConsolarrRadii.card;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Semantics(
        button: true,
        selected: selected,
        label: item.label,
        hint: item.semanticsHint,
        excludeSemantics: true,
        onTap: () => _tap(context),
        child: InkWell(
          autofocus: autofocus,
          onTap: () => _tap(context),
          borderRadius: radius,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: TouchTargets.of(context).minimum,
            ),
            // The indicator: always laid out (transparent when unselected)
            // so selecting never shifts the row.
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  color: selected ? roles.accent : const Color(0x00000000),
                  width: 2,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: ConsolarrSpacing.md,
                  vertical: ConsolarrSpacing.sm,
                ),
                child: Row(
                  children: [
                    Icon(
                      selected ? item.selectedIcon : item.icon,
                      color: selected ? roles.textPrimary : roles.textSecondary,
                    ),
                    const SizedBox(width: ConsolarrSpacing.md),
                    Expanded(
                      child: Text(
                        item.label,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          color: roles.textPrimary,
                          fontWeight: selected
                              ? ConsolarrTypeScale.bold
                              : ConsolarrTypeScale.regular,
                        ),
                      ),
                    ),
                    if (item.badge != null) ...[
                      const SizedBox(width: ConsolarrSpacing.sm),
                      item.badge!,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
