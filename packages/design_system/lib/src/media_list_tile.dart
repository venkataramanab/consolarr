// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/src/label_separators.dart';
import 'package:design_system/src/radii.dart';
import 'package:design_system/src/roles_context.dart';
import 'package:design_system/src/spacing.dart';
import 'package:design_system/src/touch_targets.dart';
import 'package:material_ui/material_ui.dart';

/// List-mode row for a media item: thumbnail, title, dot-separated metadata
/// and trailing badges.
class MediaListTile extends StatelessWidget {
  const MediaListTile({
    required this.title,
    this.metadata = const [],
    this.leading,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.semanticsLabel,
    super.key,
  });

  final String title;

  /// Metadata parts, joined with a middle dot.
  final List<String> metadata;

  /// Usually a [PosterCard]-style thumbnail; sized by the tile.
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final String? semanticsLabel;

  static const double thumbWidth = 48;
  static const double thumbHeight = 72;

  /// The text scale from which the trailing widget moves below the metadata.
  static const double stackTrailingScale = 1.5;

  /// The largest share of the width after the thumbnail the trailing widget
  /// takes beside the text.
  static const double trailingShare = 0.4;

  @override
  Widget build(BuildContext context) {
    final roles = context.roles;
    final theme = Theme.of(context);
    final separators = ConsolarrSeparators.of(context);
    final meta = separators.joinParts(metadata);
    return Semantics(
      container: true,
      button: onTap != null,
      selected: selected,
      label: semanticsLabel ?? separators.joinList([title, meta]),
      excludeSemantics: true,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Material(
        color: selected ? roles.raised : roles.card,
        borderRadius: ConsolarrRadii.card,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: TouchTargets.of(context).minimum,
            ),
            child: Padding(
              padding: const EdgeInsets.all(ConsolarrSpacing.sm),
              // The trailing widget takes the room it needs, never more than
              // 40% of what the thumbnail leaves; the text gets the rest.
              // Two flexible children would split the row 50:50 whatever the
              // trailing widget's real size, wrapping the text early and
              // floating the action mid-row. At a large text scale the
              // trailing widget moves below the metadata instead, so neither
              // the title nor the trailing widget's words are squeezed.
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final stacked =
                      MediaQuery.textScalerOf(context).scale(1) >=
                      stackTrailingScale;
                  final leadingWidth = leading == null
                      ? 0.0
                      : thumbWidth + ConsolarrSpacing.md;
                  final remaining = constraints.maxWidth - leadingWidth;
                  final textColumn = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                      if (meta.isNotEmpty)
                        Text(
                          meta,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                      if (stacked && trailing != null)
                        Padding(
                          padding: const EdgeInsets.only(
                            top: ConsolarrSpacing.xs,
                          ),
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: remaining),
                              child: trailing,
                            ),
                          ),
                        ),
                    ],
                  );
                  return Row(
                    children: [
                      if (leading != null) ...[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(
                            ConsolarrRadii.sm,
                          ),
                          child: SizedBox(
                            width: thumbWidth,
                            height: thumbHeight,
                            child: leading,
                          ),
                        ),
                        const SizedBox(width: ConsolarrSpacing.md),
                      ],
                      Expanded(child: textColumn),
                      if (!stacked && trailing != null) ...[
                        const SizedBox(width: ConsolarrSpacing.sm),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: remaining * trailingShare,
                          ),
                          child: trailing,
                        ),
                      ],
                    ],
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
