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

/// A button of a [FloatingNavBar] that does something instead of going
/// somewhere: the bar's primary "Add" action, or one entry of an action-only
/// bar.
@immutable
class FloatingNavAction {
  const FloatingNavAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.semanticsHint,
  });

  final IconData icon;

  /// Localized name. It is the screen-reader label, the long-press tooltip
  /// of an icon-only button and the visible text of an action-only bar.
  final String label;

  final VoidCallback onPressed;

  /// In an action-only bar: draw this action as the filled, primary one.
  /// Ignored for the `primaryAction` of a bar with destinations, which is
  /// always filled.
  final bool primary;

  /// Optional localized extra description.
  final String? semanticsHint;
}

/// The widest the bar gets, in dp; on a wider screen it stays centred.
const double floatingNavBarMaxWidth = 560;

/// The floating pill navigation bar. The selected destination is shown by a
/// filled icon, an indicator pill and a bold label (never colour alone) and
/// is announced as selected.
///
/// A bar's destinations may be followed by a
/// [primaryAction]: a filled, icon-only button at the end of the bar,
/// announced as a button (never as a tab, never selected). An action-only bar
/// (see [FloatingNavBar.actions]) holds just [actions], for screens that have
/// no sections of their own.
class FloatingNavBar extends StatelessWidget {
  const FloatingNavBar({
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    this.primaryAction,
    this.groupLabel,
    this.margin = _defaultMargin,
    super.key,
  }) : assert(
         selectedIndex >= -1 && selectedIndex < destinations.length,
         'selectedIndex must be -1 or a valid destination index',
       ),
       actions = const [];

  /// A bar of actions only: each shows its icon and label, none is ever
  /// selected, and one may be [FloatingNavAction.primary].
  const FloatingNavBar.actions({
    required this.actions,
    this.groupLabel,
    this.margin = _defaultMargin,
    super.key,
  }) : assert(actions.length > 0, 'actions must not be empty'),
       destinations = const [],
       selectedIndex = -1,
       onSelected = _ignoreSelection,
       primaryAction = null;

  static const EdgeInsetsGeometry _defaultMargin = EdgeInsets.fromLTRB(
    ConsolarrSpacing.xs,
    0,
    ConsolarrSpacing.xs,
    ConsolarrSpacing.md,
  );

  static void _ignoreSelection(int _) {}

  final List<FloatingNavDestination> destinations;

  /// The selected destination, or -1 when there is none.
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// The filled trailing button, for example "Add".
  final FloatingNavAction? primaryAction;

  /// The entries of an action-only bar; empty otherwise.
  final List<FloatingNavAction> actions;

  /// Optional localized name of the whole bar (for example "Series
  /// sections"), announced when a screen reader enters it.
  final String? groupLabel;

  /// Gap to the screen edges; the bar floats detached from them.
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final items = <_BarItemData>[
      for (var i = 0; i < destinations.length; i++)
        _BarItemData(
          icon: destinations[i].icon,
          selectedIcon: destinations[i].selectedIcon,
          label: destinations[i].label,
          badge: destinations[i].badge,
          hint: destinations[i].semanticsHint,
          selected: i == selectedIndex,
          onTap: () => onSelected(i),
        ),
      for (final a in actions)
        _BarItemData(
          icon: a.icon,
          selectedIcon: a.icon,
          label: a.label,
          hint: a.semanticsHint,
          primary: a.primary,
          onTap: a.onPressed,
        ),
    ];
    final touch = TouchTargets.of(context).minimum;
    // The primary action keeps its own fixed width (its touch target), and
    // the labels fit in what is left of the bar. The circle is drawn inside
    // the target, so the gap to the last label and to the bar's rounded end
    // is part of the target rather than added to it.
    final reserved = primaryAction == null ? 0.0 : touch;
    return SafeArea(
      top: false,
      child: Padding(
        padding: margin,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: floatingNavBarMaxWidth),
            child: GlassBar(
              padding: const EdgeInsets.symmetric(
                horizontal: ConsolarrSpacing.xxs,
                vertical: ConsolarrSpacing.xs,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final fit = _fitLabels(context, [
                    for (final item in items) item.label,
                  ], constraints.maxWidth - reserved);
                  final showLabels = fit != null;
                  final row = Row(
                    children: [
                      for (var i = 0; i < items.length; i++)
                        Expanded(
                          // Slots are as wide as their label needs (never
                          // under the touch target), so a long name gets room
                          // from the short ones: "Dashboard" beside "Series".
                          flex: showLabels ? (fit.slots[i] * 100).round() : 1,
                          child: _NavItem(
                            data: items[i],
                            shrink: showLabels ? fit.shrink : null,
                          ),
                        ),
                      if (primaryAction != null)
                        _PrimaryActionButton(
                          action: primaryAction!,
                          size: touch,
                        ),
                    ],
                  );
                  if (groupLabel == null) return row;
                  return Semantics(
                    container: true,
                    explicitChildNodes: true,
                    label: groupLabel,
                    child: row,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Space between the primary action's circle and the edge of its touch
/// target, each side: it keeps the circle off the last label and off the
/// bar's rounded end.
const double _actionInset = ConsolarrSpacing.xs;

/// What one slot of the bar shows: a destination or an action.
class _BarItemData {
  const _BarItemData({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.onTap,
    this.badge,
    this.hint,
    this.selected,
    this.primary = false,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final Widget? badge;
  final String? hint;

  /// Null for an action: it has no selected state at all.
  final bool? selected;

  /// Drawn as a filled pill (an action only).
  final bool primary;
  final VoidCallback onTap;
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
/// never shown. With a primary action this happens at 320dp in the en_XA
/// stress locale and at 320dp x2.0 in Arabic; nowhere else. Labels first keep their size, then shrink down to the floor.
_Fit? _fitLabels(BuildContext context, List<String> labels, double maxWidth) {
  final style = _labelStyle(context);
  final scaler = _labelScaler(context);
  final direction = Directionality.of(context);
  final natural = <double>[];
  for (final label in labels) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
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
  const _NavItem({required this.data, required this.shrink});

  final _BarItemData data;

  /// The factor the label size is multiplied by, or null for icons only.
  final double? shrink;

  @override
  Widget build(BuildContext context) {
    final roles = context.roles;
    final selected = data.selected ?? false;
    final filled = data.primary;
    final color = filled
        ? roles.onAccent
        : (selected ? roles.textPrimary : roles.textSecondary);
    final icon = Icon(selected ? data.selectedIcon : data.icon, color: color);
    final item = Semantics(
      button: true,
      // An action has no selected state: it is a button, not a tab.
      selected: data.selected,
      label: data.label,
      hint: data.hint,
      excludeSemantics: true,
      onTap: data.onTap,
      child: InkWell(
        onTap: data.onTap,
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
                        color: filled ? roles.accent : null,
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
                    if (data.badge != null)
                      PositionedDirectional(
                        end: 0,
                        top: -ConsolarrSpacing.xs,
                        child: data.badge!,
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
                        data.label,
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
        : Tooltip(message: data.label, excludeFromSemantics: true, child: item);
  }
}

/// The filled, icon-only button at the end of a bar. A button for screen
/// readers (never a tab, never selected); sighted users get the name from the
/// long-press tooltip.
class _PrimaryActionButton extends StatelessWidget {
  const _PrimaryActionButton({required this.action, required this.size});

  final FloatingNavAction action;
  final double size;

  @override
  Widget build(BuildContext context) {
    final roles = context.roles;
    return Tooltip(
      message: action.label,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        label: action.label,
        hint: action.semanticsHint,
        excludeSemantics: true,
        onTap: action.onPressed,
        // The whole touch target answers a tap; the filled circle is drawn
        // _actionInset smaller on each side.
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: action.onPressed,
          child: SizedBox.square(
            dimension: size,
            child: Padding(
              padding: const EdgeInsets.all(_actionInset),
              child: Material(
                color: roles.accent,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: action.onPressed,
                  child: Icon(action.icon, color: roles.onAccent),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
