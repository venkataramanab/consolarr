// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:design_system/src/label_separators.dart';
import 'package:design_system/src/radii.dart';
import 'package:design_system/src/roles_context.dart';
import 'package:design_system/src/spacing.dart';
import 'package:material_ui/material_ui.dart';

/// Builds the artwork. [cacheWidth] is the display width in physical pixels:
/// pass it to the image decoder so posters are decoded at display size.
typedef ArtworkBuilder = Widget Function(BuildContext context, int cacheWidth);

/// Neutral placeholder for missing or failed artwork. Decorative, hidden from
/// screen readers.
class ArtworkPlaceholder extends StatelessWidget {
  const ArtworkPlaceholder({this.icon = Icons.image_outlined, super.key});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final roles = context.roles;
    return ExcludeSemantics(
      child: ColoredBox(
        color: roles.raised,
        child: Center(child: Icon(icon, color: roles.textTertiary, size: 32)),
      ),
    );
  }
}

/// Opacity of the page colour behind the card's text. Over the worst artwork
/// for the theme (white under dark, black under light) it alone keeps the
/// secondary text at 8.0:1 (dark) and 7.35:1 (light); the card's bottom
/// gradient only adds to it. `poster_card_text_contrast_test` measures both
/// together on every line and fails from about 0.65 down.
const _textScrim = 0.94;

/// A poster tile: artwork with a scrim and the title over it, badges on top.
class PosterCard extends StatelessWidget {
  const PosterCard({
    required this.title,
    this.subtitle,
    this.imageBuilder,
    this.badges = const [],
    this.onTap,
    this.onLongPress,
    this.aspectRatio = 2 / 3,
    this.selected = false,
    this.semanticsLabel,
    this.subtitleMaxLines = 1,
    super.key,
  }) : assert(subtitleMaxLines > 0);

  final String title;
  final String? subtitle;

  /// Null shows [ArtworkPlaceholder].
  final ArtworkBuilder? imageBuilder;

  /// Compact badges drawn at the top leading corner (use sparingly).
  final List<Widget> badges;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double aspectRatio;
  final bool selected;

  /// Overrides the default `title, subtitle` announcement.
  final String? semanticsLabel;

  /// Lines the subtitle may take before it ends in an ellipsis. Screen
  /// readers always hear the whole subtitle.
  ///
  /// The title takes up to two lines. When both do not fit the card's height
  /// (a small card, large text), the subtitle gives up lines first, then the
  /// title: text is shortened, never cut by the card's edge.
  final int subtitleMaxLines;

  /// Lines for the title and the subtitle (0: hidden) so that both fit
  /// [height], measured with the styles and text scaler they are drawn with.
  (int, int) _fitLines(
    BuildContext context,
    double width,
    double height,
    TextStyle titleStyle,
    TextStyle? subtitleStyle,
  ) {
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final locale = Localizations.maybeLocaleOf(context);
    double measure(String text, TextStyle? style, int lines) {
      if (lines == 0) return 0;
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: direction,
        textScaler: scaler,
        maxLines: lines,
        ellipsis: '\u2026',
        locale: locale,
      )..layout(maxWidth: width);
      final h = painter.height;
      painter.dispose();
      return h;
    }

    final sub = subtitle;
    var titleLines = 2;
    var subtitleLines = sub == null ? 0 : subtitleMaxLines;
    double total() =>
        measure(title, titleStyle, titleLines) +
        (sub == null ? 0 : measure(sub, subtitleStyle, subtitleLines));
    while (total() > height) {
      if (subtitleLines > 1) {
        subtitleLines--;
      } else if (titleLines > 1) {
        titleLines--;
      } else if (subtitleLines == 1) {
        subtitleLines = 0;
      } else {
        break;
      }
    }
    return (titleLines, subtitleLines);
  }

  @override
  Widget build(BuildContext context) {
    final roles = context.roles;
    final theme = Theme.of(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return AspectRatio(
      aspectRatio: aspectRatio,
      child: Semantics(
        container: true,
        button: onTap != null,
        selected: selected,
        label:
            semanticsLabel ??
            ConsolarrSeparators.of(context).joinList([title, subtitle]),
        excludeSemantics: true,
        onTap: onTap,
        onLongPress: onLongPress,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 160.0;
            final cacheWidth = (width * dpr).round().clamp(1, 4096);
            final base = DefaultTextStyle.of(context).style;
            final titleStyle = base.merge(theme.textTheme.labelLarge);
            final subtitleStyle = base.merge(
              theme.textTheme.bodySmall?.copyWith(color: roles.textSecondary),
            );
            final (titleLines, subtitleLines) = constraints.maxHeight.isFinite
                ? _fitLines(
                    context,
                    math.max(0, width - 2 * ConsolarrSpacing.sm),
                    constraints.maxHeight - 2 * ConsolarrSpacing.sm,
                    titleStyle,
                    subtitleStyle,
                  )
                : (2, subtitle == null ? 0 : subtitleMaxLines);
            return ClipRRect(
              borderRadius: ConsolarrRadii.card,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  imageBuilder?.call(context, cacheWidth) ??
                      const ArtworkPlaceholder(),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.center,
                          end: Alignment.bottomCenter,
                          colors: [
                            roles.page.withValues(alpha: 0),
                            roles.page.withValues(alpha: 0.94),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // The text keeps its own scrim, however far up the card
                  // it reaches at a large size: a short fade, then the
                  // page colour at the strength that keeps 4.5:1 over any
                  // artwork behind every line.
                  PositionedDirectional(
                    start: 0,
                    end: 0,
                    bottom: 0,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          height: ConsolarrSpacing.md,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  roles.page.withValues(alpha: 0),
                                  roles.page.withValues(alpha: _textScrim),
                                ],
                              ),
                            ),
                          ),
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: roles.page.withValues(alpha: _textScrim),
                          ),
                          child: Padding(
                            padding: const EdgeInsetsDirectional.fromSTEB(
                              ConsolarrSpacing.sm,
                              0,
                              ConsolarrSpacing.sm,
                              ConsolarrSpacing.sm,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  maxLines: titleLines,
                                  overflow: TextOverflow.ellipsis,
                                  style: titleStyle,
                                ),
                                if (subtitle != null && subtitleLines > 0)
                                  Text(
                                    subtitle!,
                                    maxLines: subtitleLines,
                                    overflow: TextOverflow.ellipsis,
                                    style: subtitleStyle,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (badges.isNotEmpty)
                    PositionedDirectional(
                      start: ConsolarrSpacing.xs,
                      end: ConsolarrSpacing.xs,
                      top: ConsolarrSpacing.xs,
                      child: Wrap(
                        spacing: ConsolarrSpacing.xs,
                        runSpacing: ConsolarrSpacing.xs,
                        children: badges,
                      ),
                    ),
                  if (selected)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: ConsolarrRadii.card,
                        border: Border.all(color: roles.accent, width: 3),
                      ),
                    ),
                  Positioned.fill(
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(onTap: onTap, onLongPress: onLongPress),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
