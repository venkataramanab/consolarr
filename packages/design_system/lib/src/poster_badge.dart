// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/src/radii.dart';
import 'package:design_system/src/roles_context.dart';
import 'package:design_system/src/spacing.dart';
import 'package:design_system/src/status_chip.dart';
import 'package:design_system/src/type_scale.dart';
import 'package:material_ui/material_ui.dart';

/// Largest text scale a badge follows: badges sit on artwork, so they must
/// stay small (the name is in the card's semantics at any size).
const double _maxBadgeScale = 1.3;

/// A small status pill for the corner of a [PosterCard].
///
/// With a [label] it is an icon and one line of text (the `caption` token);
/// without one it is the icon alone and [semanticsLabel] names it for screen
/// readers. Status is never colour alone: the icon shape differs per state and
/// the tone is only a soft extra. Use at most one labelled badge per card and
/// icon-only badges for the rest, so the strip stays thin.
class PosterBadge extends StatelessWidget {
  const PosterBadge({
    required this.icon,
    this.label,
    this.semanticsLabel,
    this.tone = StatusTone.neutral,
    super.key,
  }) : assert(
         label != null || semanticsLabel != null,
         'An icon-only badge needs a semanticsLabel.',
       );

  final IconData icon;

  /// Visible text; null shows the icon only.
  final String? label;

  /// Name for screen readers (defaults to [label]).
  final String? semanticsLabel;
  final StatusTone tone;

  @override
  Widget build(BuildContext context) {
    final roles = context.roles;
    final theme = Theme.of(context);
    final color = switch (tone) {
      StatusTone.success => roles.success,
      StatusTone.warning => roles.warning,
      StatusTone.error => roles.error,
      StatusTone.info => roles.accent,
      StatusTone.neutral => roles.textTertiary,
    };
    return Semantics(
      label: semanticsLabel ?? label,
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: roles.raised,
          borderRadius: ConsolarrRadii.chip,
          border: Border.all(color: color),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: ConsolarrSpacing.xs + ConsolarrSpacing.xxs,
            vertical: ConsolarrSpacing.xxs,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: color),
              if (label != null) ...[
                const SizedBox(width: ConsolarrSpacing.xxs),
                Flexible(
                  child: Text(
                    label!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: MediaQuery.textScalerOf(context)
                        .clamp(maxScaleFactor: _maxBadgeScale),
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontSize: ConsolarrTypeScale.caption.fontSize,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
