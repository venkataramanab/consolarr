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
      ConsolarrSpacing.xs,
      0,
      ConsolarrSpacing.xs,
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
            horizontal: ConsolarrSpacing.xxs,
            vertical: ConsolarrSpacing.xs,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final fit = _fitLabels(
                context,
                destinations,
                constraints.maxWidth,
              );
              final showLabels = fit != null;
              return Row(
                children: [
                  for (var i = 0; i < destinations.length; i++)
                    Expanded(
                      // Slots are as wide as their label needs (never under
                      // the touch target), so a long name gets room from the
                      // short ones: "Dashboard" beside "Series".
                      flex: showLabels ? (fit.slots[i] * 100).round() : 1,
                      child: _NavItem(
                        destination: destinations[i],
                        selected: i == selectedIndex,
                        shrink: showLabels ? fit.shrink : null,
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

/// Smallest label size in sp: below it a long set of names gives way to icons
/// only. Between this and the caption size the labels shrink to fit.
const double _minLabelSize = 10.5;

final double _labelFontSize = ConsolarrTypeScale.caption.fontSize!;

/// Horizontal padding inside one item, each side: neighbouring labels keep at
/// least twice this between them.
const double _itemPadding = 2;

TextStyle _labelStyle(BuildContext context) {
  final theme = Theme.of(context);
  return (theme.textTheme.labelLarge ?? const TextStyle()).copyWith(
    // Always the strongest text colour and weight: at the caption size a
    // secondary tint or a regular weight fails the 4.5:1 guideline. The
    // selection shows in the filled icon and the indicator pill instead.
    color: context.roles.textPrimary,
    fontSize: _labelFontSize,
    fontWeight: ConsolarrTypeScale.bold,
  );
}

TextScaler _labelScaler(BuildContext context) =>
    MediaQuery.textScalerOf(context).clamp(maxScaleFactor: _maxLabelScale);

/// Narrowest slot: the touch target.
const double _minSlot = ConsolarrSpacing.minTapTarget;

/// How the labels fit: the slot width of each, and the factor (at most 1)
/// the labels' text scale is multiplied by.
typedef _Fit = ({List<double> slots, double shrink});

/// The label sizing for [maxWidth], or null when the labels do not fit side
/// by side even at [_minLabelSize]. Then (six items on a 320dp phone with the
/// pseudo-locale at a large text scale) the whole bar drops to icons only,
/// with the full names in the semantics and a tooltip: a half-cut label is
/// never shown. Labels first keep their size, then shrink down to the floor.
_Fit? _fitLabels(
  BuildContext context,
  List<FloatingNavDestination> destinations,
  double maxWidth,
) {
  final style = _labelStyle(context);
  final scaler = _labelScaler(context);
  final direction = Directionality.of(context);
  final natural = <double>[];
  for (final d in destinations) {
    final painter = TextPainter(
      text: TextSpan(text: d.label, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    natural.add(painter.width);
    painter.dispose();
  }
  List<double> slotsAt(double shrink) => [
    for (final w in natural) math.max(_minSlot, w * shrink + 2 * _itemPadding),
  ];
  // No tolerance: every slot must keep its full width (the touch target).
  bool fits(List<double> slots) =>
      slots.fold<double>(0, (a, b) => a + b) <= maxWidth;

  final scaledSize = scaler.scale(_labelFontSize);
  final floor = math.min(1.0, _minLabelSize / scaledSize);
  if (fits(slotsAt(1))) return (slots: slotsAt(1), shrink: 1);
  if (!fits(slotsAt(floor))) return null;
  var high = 1.0;
  var low = floor;
  for (var i = 0; i < 12; i++) {
    final mid = (high + low) / 2;
    if (fits(slotsAt(mid))) {
      low = mid;
    } else {
      high = mid;
    }
  }
  return (slots: slotsAt(low), shrink: low);
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.destination,
    required this.selected,
    required this.shrink,
    required this.onTap,
  });

  final FloatingNavDestination destination;
  final bool selected;

  /// The factor the label size is multiplied by, or null for icons only.
  final double? shrink;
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
                if (shrink != null)
                  // The bar checked that it fits at this size.
                  SizedBox(
                    width: double.infinity,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        destination.label,
                        maxLines: 1,
                        softWrap: false,
                        textScaler: TextScaler.linear(
                          _labelScaler(context).scale(_labelFontSize) /
                              _labelFontSize *
                              shrink!,
                        ),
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
    // Icons only: the tooltip shows the name on long press. It stays out of
    // the semantics: the item's own label already carries the name, and a
    // second node would make TalkBack read it twice.
    return shrink != null
        ? item
        : Tooltip(
            message: destination.label,
            excludeFromSemantics: true,
            child: item,
          );
  }
}
