// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'text_contrast.dart';

/// Android tap targets are at least 48x48 dp.
Future<void> expectTapTargets(WidgetTester tester) async {
  final handle = tester.ensureSemantics();
  try {
    // Semantics are only built on the next frame after being enabled; without
    // this pump the guidelines would pass vacuously on an empty tree.
    await tester.pump();
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  } finally {
    handle.dispose();
  }
}

/// Every tappable element has a semantic label.
Future<void> expectLabeledTapTargets(WidgetTester tester) async {
  final handle = tester.ensureSemantics();
  try {
    // Semantics are only built on the next frame after being enabled; without
    // this pump the guidelines would pass vacuously on an empty tree.
    await tester.pump();
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  } finally {
    handle.dispose();
  }
}

/// The labels of text that the viewport (or the screen) clips: only part
/// of it is painted there, so the contrast guideline, which reads pixels,
/// cannot judge it at this scroll position. Such text is judged once it is
/// scrolled fully into view (see [expectTextContrastWhileScrolling]).
Set<String> clippedLabels(WidgetTester tester) =>
    _labelClipping(tester).clipped;

/// The labels present on screen now, the ones among them that are cut, and
/// for each cut label its largest visible slice (in screen coordinates) with
/// the share of its box that slice is.
typedef _Clipping = ({
  Set<String> present,
  Set<String> clipped,
  Map<String, (Rect, double)> slices,
});

_Clipping _labelClipping(WidgetTester tester) {
  final out = <String>{};
  final present = <String>{};
  final slices = <String, (Rect, double)>{};
  final view = tester.binding.renderViews.first;
  final root = view.owner?.semanticsOwner?.rootSemanticsNode;
  if (root == null) return (present: present, clipped: out, slices: slices);
  final screen = Offset.zero & view.size;

  Rect toGlobal(SemanticsNode node, Rect rect) {
    var r = rect;
    for (SemanticsNode? n = node; n != null; n = n.parent) {
      final t = n.transform;
      if (t != null) r = MatrixUtils.transformRect(t, r);
    }
    return r;
  }

  void visit(SemanticsNode node) {
    if (node.label.trim().isNotEmpty) {
      final clip = node.parentPaintClipRect;
      // The clip is in the node's own coordinate system.
      final visible = clip == null
          ? screen
          : toGlobal(node, clip).intersect(screen);
      for (final element in find.text(node.label).hitTestable().evaluate()) {
        final box = element.renderObject;
        if (box is! RenderBox) continue;
        final sample = MatrixUtils.transformRect(
          box.getTransformTo(null),
          box.paintBounds,
        );
        // A screen can repeat a string (a section title and its switch): an
        // element that does not lie on this node belongs to another one.
        final own = toGlobal(node, node.rect).intersect(sample);
        if (own.width <= 0 || own.height <= 0) continue;
        present.add(node.label);
        if (!_containsRect(visible, sample)) {
          out.add(node.label);
          final slice = sample.intersect(visible);
          final area = sample.width * sample.height;
          final share = slice.width <= 0 || slice.height <= 0 || area <= 0
              ? 0.0
              : slice.width * slice.height / area;
          final best = slices[node.label];
          if (best == null || share > best.$2) {
            slices[node.label] = (slice, share);
          }
        }
      }
    }
    node.visitChildren((c) {
      visit(c);
      return true;
    });
  }

  visit(root);
  return (present: present, clipped: out, slices: slices);
}

bool _containsRect(Rect outer, Rect inner) =>
    inner.left >= outer.left - 0.5 &&
    inner.top >= outer.top - 0.5 &&
    inner.right <= outer.right + 0.5 &&
    inner.bottom <= outer.bottom + 0.5;

/// Runs [expectTextContrast] at every scroll position of the first
/// scrollable (top to bottom, half a viewport at a time), skipping at each
/// position only the nodes that position clips, so that every node is judged
/// while it is fully visible. [skipLabels] works as in [expectTextContrast].
///
/// A label that is clipped wherever it appears (a paragraph taller than the
/// viewport at a large text scale) is not skipped: it is judged on its largest
/// visible slice, and only when less than [minSlice] of it is ever visible
/// does it fail, naming the label, unless it is in [skipLabels]. The automatic
/// skip must not become a permanent exemption.
Future<void> expectTextContrastWhileScrolling(
  WidgetTester tester, {
  Set<String> skipLabels = const {},
  double minSlice = 0.5,
}) async {
  final scrollable = find.byType(Scrollable).first;
  final state = tester.state<ScrollableState>(scrollable);
  final position = state.position;
  final step = position.viewportDimension / 2;
  final max = position.maxScrollExtent;
  // `pump`, not `pumpAndSettle`: a running spinner never settles.
  Future<void> frame() async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  final everClipped = <String>{};
  final everJudged = <String>{};
  // label -> (offset, slice, share) of its best slice over all positions.
  final best = <String, (double, Rect, double)>{};
  position.jumpTo(0);
  await frame();
  try {
    for (var offset = 0.0; ; offset += step) {
      final at = offset > max ? max : offset;
      position.jumpTo(at);
      await frame();
      // Semantics are only built on the next frame after being enabled.
      final handle = tester.ensureSemantics();
      await tester.pump();
      final clipping = _labelClipping(tester);
      everClipped.addAll(clipping.clipped);
      everJudged.addAll(clipping.present.difference(clipping.clipped));
      for (final e in clipping.slices.entries) {
        final known = best[e.key];
        if (known == null || e.value.$2 > known.$3) {
          best[e.key] = (at, e.value.$1, e.value.$2);
        }
      }
      final skip = {...skipLabels, ...clipping.clipped};
      handle.dispose();
      await expectTextContrast(tester, skipLabels: skip);
      if (at >= max) break;
    }

    final never = everClipped.difference(everJudged).difference(skipLabels);
    final unjudgeable = [
      for (final label in never)
        if ((best[label]?.$3 ?? 0) < minSlice) label,
    ]..sort();
    if (unjudgeable.isNotEmpty) {
      throw TestFailure(
        'Text clipped at every scroll position, with less than '
        '${(minSlice * 100).round()}% of it ever visible, so its contrast '
        'cannot be judged: ${unjudgeable.join(' | ')}. Make it fully visible '
        'somewhere, or name it in skipLabels with a reason.',
      );
    }
    // The rest are judged on their largest visible slice, at the position
    // where it is largest.
    final byOffset = <double, Map<String, Rect>>{};
    for (final label in never) {
      final b = best[label]!;
      (byOffset[b.$1] ??= {})[label] = b.$2;
    }
    for (final entry in byOffset.entries) {
      position.jumpTo(entry.key);
      await frame();
      final handle = tester.ensureSemantics();
      await tester.pump();
      final clipping = _labelClipping(tester);
      handle.dispose();
      await expectTextContrast(
        tester,
        skipLabels: {
          ...skipLabels,
          ...clipping.clipped.difference(entry.value.keys.toSet()),
        },
        slices: entry.value,
      );
    }
  } finally {
    position.jumpTo(0);
    await frame();
  }
}

/// Text meets the WCAG contrast guideline against what is rendered behind it.
///
/// [skipLabels] exempts individual nodes by their exact semantics label. It
/// exists for a node the guideline cannot judge (text over an image, say);
/// name the one node, say why at the call site, and never skip a whole size or
/// screen. Prefer fixing the screen: [TextContrastGuideline] reads the glyph
/// colour, not the anti-aliasing blends, and samples only the text's own box.
/// [slices] limits the sample of a label to a part of its box (screen
/// coordinates): used for text that is only partly visible.
Future<void> expectTextContrast(
  WidgetTester tester, {
  Set<String> skipLabels = const {},
  Map<String, Rect> slices = const {},
}) async {
  final handle = tester.ensureSemantics();
  try {
    // Semantics are only built on the next frame after being enabled; without
    // this pump the guidelines would pass vacuously on an empty tree.
    await tester.pump();
    await expectLater(
      tester,
      meetsGuideline(
        TextContrastGuideline(skipLabels: skipLabels, slices: slices),
      ),
    );
  } finally {
    handle.dispose();
  }
}

/// All three guidelines.
Future<void> expectAccessible(WidgetTester tester) async {
  await expectTapTargets(tester);
  await expectLabeledTapTargets(tester);
  await expectTextContrast(tester);
}
