// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:design_system/src/glass_bar.dart';
import 'package:design_system/src/radii.dart';
import 'package:design_system/src/roles_context.dart';
import 'package:design_system/src/spacing.dart';
import 'package:design_system/src/touch_targets.dart';
import 'package:design_system/src/type_scale.dart';
import 'package:material_ui/material_ui.dart';

/// One destination of a [FloatingNavBar].
@immutable
class FloatingNavDestination {
  const FloatingNavDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.badge,
    this.semanticsHint,
  });

  final IconData icon;
  final IconData selectedIcon;

  /// Localized label, always visible.
  final String label;

  /// Optional badge drawn on the icon (for example a count or dot).
  final Widget? badge;

  /// Optional localized extra description (for example "2 alerts").
  final String? semanticsHint;
}

/// The floating pill navigation bar. The selected destination is shown by a
/// filled icon, an indicator pill and a bold label (never colour alone) and
/// is announced as selected.
class FloatingNavBar extends StatelessWidget {
  const FloatingNavBar({
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    this.margin = const EdgeInsets.fromLTRB(
      ConsolarrSpacing.sm,
      0,
      ConsolarrSpacing.sm,
      ConsolarrSpacing.md,
    ),
    super.key,
  });

  final List<FloatingNavDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// Gap to the screen edges; the bar floats detached from them.
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: margin,
        child: GlassBar(
          padding: const EdgeInsets.symmetric(
            horizontal: ConsolarrSpacing.xs,
            vertical: ConsolarrSpacing.xs,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final slots = _labelSlots(
                context,
                destinations,
                constraints.maxWidth,
              );
              final showLabels = slots != null;
              return Row(
                children: [
                  for (var i = 0; i < destinations.length; i++)
                    Expanded(
                      // Slots are as wide as their label needs (never under
                      // the touch target), so a long name gets room from the
                      // short ones: "Dashboard" beside "Series".
                      flex: showLabels ? (slots[i] * 100).round() : 1,
                      child: _NavItem(
                        destination: destinations[i],
                        selected: i == selectedIndex,
                        showLabel: showLabels,
                        onTap: () => onSelected(i),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Largest text scale the bar's labels follow.
const double _maxLabelScale = 1.2;

/// Horizontal padding inside one item, each side.
const double _itemPadding = ConsolarrSpacing.xxs;

TextStyle _labelStyle(BuildContext context) {
  final theme = Theme.of(context);
  return (theme.textTheme.labelLarge ?? const TextStyle()).copyWith(
    // Always the strongest text colour and weight: at the caption size a
    // secondary tint or a regular weight fails the 4.5:1 guideline. The
    // selection shows in the filled icon and the indicator pill instead.
    color: context.roles.textPrimary,
    fontSize: ConsolarrTypeScale.caption.fontSize,
    fontWeight: ConsolarrTypeScale.bold,
  );
}

TextScaler _labelScaler(BuildContext context) =>
    MediaQuery.textScalerOf(context).clamp(maxScaleFactor: _maxLabelScale);

/// Narrowest slot: the touch target.
const double _minSlot = ConsolarrSpacing.minTapTarget;

/// The width each slot needs to show its label whole at full size, or null
/// when they do not all fit [maxWidth] side by side. Then (five or six items
/// on a 320dp phone with a long translation, the pseudo-locale, a large text
/// scale) the whole bar drops to icons only, with the full names in the
/// semantics and a tooltip: a half-cut or shrunk label is never shown.
List<double>? _labelSlots(
  BuildContext context,
  List<FloatingNavDestination> destinations,
  double maxWidth,
) {
  final style = _labelStyle(context);
  final scaler = _labelScaler(context);
  final direction = Directionality.of(context);
  final slots = <double>[];
  var total = 0.0;
  for (final d in destinations) {
    final painter = TextPainter(
      text: TextSpan(text: d.label, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    final slot = math.max(_minSlot, width + 2 * _itemPadding);
    slots.add(slot);
    total += slot;
  }
  // A sub-pixel tolerance: the FittedBox below absorbs the difference.
  return total <= maxWidth + 1 ? slots : null;
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.destination,
    required this.selected,
    required this.showLabel,
    required this.onTap,
  });

  final FloatingNavDestination destination;
  final bool selected;
  final bool showLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final roles = context.roles;
    final color = selected ? roles.textPrimary : roles.textSecondary;
    final icon = Icon(
      selected ? destination.selectedIcon : destination.icon,
      color: color,
    );
    final item = Semantics(
      button: true,
      selected: selected,
      label: destination.label,
      hint: destination.semanticsHint,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: ConsolarrRadii.bar,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: TouchTargets.of(context).minimum,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              vertical: ConsolarrSpacing.xs,
              horizontal: _itemPadding,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: ConsolarrRadii.chip,
                        border: Border.all(
                          color: selected
                              ? roles.accent
                              : const Color(0x00000000),
                          width: 2,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: ConsolarrSpacing.md,
                          vertical: ConsolarrSpacing.xxs,
                        ),
                        child: icon,
                      ),
                    ),
                    if (destination.badge != null)
                      PositionedDirectional(
                        end: 0,
                        top: -ConsolarrSpacing.xs,
                        child: destination.badge!,
                      ),
                  ],
                ),
                if (showLabel)
                  // Shown at its natural size (the bar checked that it fits).
                  SizedBox(
                    width: double.infinity,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        destination.label,
                        maxLines: 1,
                        softWrap: false,
                        textScaler: _labelScaler(context),
                        style: _labelStyle(context),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    // Icons only: the tooltip shows the name on long press; the semantics
    // label (which excludes the tooltip's) already carries it.
    return showLabel ? item : Tooltip(message: destination.label, child: item);
  }
}
