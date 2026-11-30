// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:design_system/src/label_separators.dart';
import 'package:design_system/src/radii.dart';
import 'package:design_system/src/roles_context.dart';
import 'package:design_system/src/spacing.dart';
import 'package:design_system/src/touch_targets.dart';
import 'package:flutter/rendering.dart';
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
              // 40% of what the thumbnail leaves, and never less than its
              // longest unbreakable word. Where that word does not fit in 40%
              // (a status chip at a narrow width or a larger text scale), or
              // at a large text scale, it moves below the metadata instead:
              // a chip never breaks mid-word and the title is not squeezed.
              child: Row(
                children: [
                  if (leading != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(ConsolarrRadii.sm),
                      child: SizedBox(
                        width: thumbWidth,
                        height: thumbHeight,
                        child: leading,
                      ),
                    ),
                    const SizedBox(width: ConsolarrSpacing.md),
                  ],
                  Expanded(
                    child: _TileBody(
                      forceStacked:
                          MediaQuery.textScalerOf(context).scale(1) >=
                          stackTrailingScale,
                      textDirection: Directionality.of(context),
                      text: Column(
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
                        ],
                      ),
                      trailing: trailing,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _Slot { text, trailing }

/// The text column with the trailing widget beside it, or below it when the
/// trailing widget's longest word needs more than [MediaListTile.trailingShare]
/// of the width, or when [forceStacked].
class _TileBody extends SlottedMultiChildRenderObjectWidget<_Slot, RenderBox> {
  const _TileBody({
    required this.text,
    required this.trailing,
    required this.forceStacked,
    required this.textDirection,
  });

  final Widget text;
  final Widget? trailing;
  final bool forceStacked;
  final TextDirection textDirection;

  @override
  Iterable<_Slot> get slots => _Slot.values;

  @override
  Widget? childForSlot(_Slot slot) => switch (slot) {
    _Slot.text => text,
    _Slot.trailing => trailing,
  };

  @override
  _RenderTileBody createRenderObject(BuildContext context) =>
      _RenderTileBody(forceStacked: forceStacked, textDirection: textDirection);

  @override
  void updateRenderObject(BuildContext context, _RenderTileBody renderObject) {
    renderObject
      ..forceStacked = forceStacked
      ..textDirection = textDirection;
  }
}

class _RenderTileBody extends RenderBox
    with SlottedContainerRenderObjectMixin<_Slot, RenderBox> {
  _RenderTileBody({
    required bool forceStacked,
    required TextDirection textDirection,
  }) : _forceStacked = forceStacked,
       _textDirection = textDirection;

  bool _forceStacked;
  set forceStacked(bool value) {
    if (_forceStacked == value) return;
    _forceStacked = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (_textDirection == value) return;
    _textDirection = value;
    markNeedsLayout();
  }

  RenderBox get _text => childForSlot(_Slot.text)!;
  RenderBox? get _trailing => childForSlot(_Slot.trailing);

  static const double _gap = ConsolarrSpacing.sm;
  static const double _stackedGap = ConsolarrSpacing.xs;

  /// The width the trailing widget gets beside the text, or null to put it
  /// below.
  double? _besideWidth(double maxWidth) {
    final trailing = _trailing;
    if (trailing == null || _forceStacked || !maxWidth.isFinite) return null;
    final cap = maxWidth * MediaListTile.trailingShare;
    final minWord = trailing.getMinIntrinsicWidth(double.infinity);
    if (minWord > cap) return null;
    return math.min(trailing.getMaxIntrinsicWidth(double.infinity), cap);
  }

  @override
  void performLayout() {
    size = _layoutChildren(constraints, ChildLayoutHelper.layoutChild);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _layoutChildren(constraints, ChildLayoutHelper.dryLayoutChild);

  Size _layoutChildren(
    BoxConstraints constraints,
    Size Function(RenderBox, BoxConstraints) layoutChild,
  ) {
    final maxWidth = constraints.maxWidth;
    final trailing = _trailing;
    final beside = _besideWidth(maxWidth);
    final double width;
    final double height;
    if (trailing == null) {
      final textSize = layoutChild(_text, BoxConstraints(maxWidth: maxWidth));
      width = maxWidth;
      height = textSize.height;
      _place(_text, 0, 0, textSize.width, maxWidth);
    } else if (beside != null) {
      final trailingSize = layoutChild(
        trailing,
        BoxConstraints(maxWidth: beside),
      );
      final textSize = layoutChild(
        _text,
        BoxConstraints(maxWidth: maxWidth - _gap - trailingSize.width),
      );
      width = maxWidth;
      height = math.max(textSize.height, trailingSize.height);
      _place(_text, 0, (height - textSize.height) / 2, textSize.width, width);
      _placeEnd(
        trailing,
        (height - trailingSize.height) / 2,
        trailingSize,
        width,
      );
    } else {
      final textSize = layoutChild(_text, BoxConstraints(maxWidth: maxWidth));
      final trailingSize = layoutChild(
        trailing,
        BoxConstraints(maxWidth: maxWidth),
      );
      width = maxWidth;
      height = textSize.height + _stackedGap + trailingSize.height;
      _place(_text, 0, 0, textSize.width, width);
      _place(
        trailing,
        0,
        textSize.height + _stackedGap,
        trailingSize.width,
        width,
      );
    }
    return constraints.constrain(Size(width, height));
  }

  // Offsets are set only in a real layout (a dry layout has no parent data
  // worth writing, and writing it is harmless).
  void _place(RenderBox child, double dx, double dy, double w, double width) {
    final x = _textDirection == TextDirection.ltr ? dx : width - dx - w;
    (child.parentData! as BoxParentData).offset = Offset(x, dy);
  }

  void _placeEnd(RenderBox child, double dy, Size childSize, double width) {
    final x = _textDirection == TextDirection.ltr
        ? width - childSize.width
        : 0.0;
    (child.parentData! as BoxParentData).offset = Offset(x, dy);
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    final trailing = _trailing;
    return math.max(
      _text.getMinIntrinsicWidth(height),
      trailing?.getMinIntrinsicWidth(height) ?? 0,
    );
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    final trailing = _trailing;
    return _text.getMaxIntrinsicWidth(height) +
        (trailing == null ? 0 : _gap + trailing.getMaxIntrinsicWidth(height));
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      getDryLayout(BoxConstraints(maxWidth: width)).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in children) {
      context.paintChild(
        child,
        offset + (child.parentData! as BoxParentData).offset,
      );
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in children) {
      final hit = result.addWithPaintOffset(
        offset: (child.parentData! as BoxParentData).offset,
        position: position,
        hitTest: (result, transformed) =>
            child.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }

  @override
  Iterable<RenderBox> get children => [
    ?childForSlot(_Slot.text),
    ?childForSlot(_Slot.trailing),
  ];
}
