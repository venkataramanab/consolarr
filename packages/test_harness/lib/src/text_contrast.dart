// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// WCAG 2 text contrast, read from the rendered pixels.
///
/// This replaces Flutter's own `textContrastGuideline` (a
/// `@visibleForTesting` class we would have to subclass, with a lint
/// suppression, to exempt single nodes). It walks the same semantics tree and
/// uses the same thresholds (4.5:1, or 3:1 for large text), but reads the
/// pixels differently, because two things in Flutter's sampler misjudge real
/// text:
///
///  * It samples the text box **plus 4 px** on every side, so a neighbour
///    closer than that (a button, a spinner, a divider) is counted as text or
///    page colour.
///  * It takes the **most frequent** light and dark colours of the box. Thin
///    text (12 px strokes about a pixel wide) is mostly anti-aliasing blends
///    of ink and page, so the commonest "dark" colour is a grey that was
///    never painted as text.
///
/// Here the sample is exactly the text's paint box. The page colour is the
/// most frequent colour in it. The other pixels are split by whether they are
/// lighter or darker than the page, and only the larger side is the text: a
/// stray mark on the other side of the page (an underline in another colour, a
/// cursor, a lone dot) is not what is being read. The ink is then the 90th
/// percentile of those pixels' contrast with the page, so a colour needs real
/// coverage (at least a tenth of the text's pixels) to count: one dark pixel,
/// a one-letter span or a hairline cannot lift the result, and the caret of a
/// focused field is left out of the sample. Anti-aliasing blends are never
/// farther from the page than the ink, so this cannot be fooled upwards by
/// them either.
///
/// When the text's **declared colour** is known, the ink is judged only from
/// pixels that lie between the page and that colour (the glyphs and their
/// anti-aliasing blends, also under an opacity). A mark painted beyond the
/// declared colour, such as a black underline or a bar under mid-grey text,
/// is not the text and cannot raise the result, whatever share of the box it
/// covers. When the text covers most of its box, the page colour is taken from
/// the pixels that are not the declared colour, so the ink is never mistaken
/// for the page. Without a declared colour, or when nothing painted is
/// compatible with it (a shader or a colour filter), the percentile rule above
/// applies.
class TextContrastGuideline extends AccessibilityGuideline {
  /// Judges every text node except those whose label is in [skipLabels].
  const TextContrastGuideline({
    this.skipLabels = const {},
    this.slices = const {},
  });

  /// Exact semantics labels that are not judged.
  final Set<String> skipLabels;

  /// For a label of text that is only partly visible: the part of its box (in
  /// screen coordinates) to sample instead of the whole box.
  final Map<String, Rect> slices;

  static const double _normalRatio = 4.5;
  static const double _largeRatio = 3.0;
  static const int _largeSize = 18;
  static const int _boldLargeSize = 14;
  static const double _defaultFontSize = 12;
  static const double _tolerance = -0.01;

  @override
  String get description => 'Text contrast should follow WCAG guidelines';

  @override
  Future<Evaluation> evaluate(WidgetTester tester) async {
    var result = const Evaluation.pass();
    for (final renderView in tester.binding.renderViews) {
      final layer = renderView.debugLayer! as OffsetLayer;
      final root = renderView.owner!.semanticsOwner!.rootSemanticsNode!;
      late ui.Image image;
      final data = await tester.binding.runAsync<ByteData?>(() async {
        // Same pixel ratio as the layer's last transform, or the dimensions
        // would not match.
        final ratio = 1 / renderView.flutterView.devicePixelRatio;
        image = await layer.toImage(renderView.paintBounds, pixelRatio: ratio);
        final bytes = await image.toByteData();
        image.dispose();
        return bytes;
      });
      result += await _node(root, tester, image, data!, renderView);
    }
    return result;
  }

  Future<Evaluation> _node(
    SemanticsNode node,
    WidgetTester tester,
    ui.Image image,
    ByteData bytes,
    RenderView renderView,
  ) async {
    var result = const Evaluation.pass();
    final disabled = node.flagsCollection.isEnabled == ui.Tristate.isFalse;
    if (node.isInvisible ||
        node.isMergedIntoParent ||
        node.flagsCollection.isHidden ||
        disabled) {
      return result;
    }
    final data = node.getSemanticsData();
    final children = <SemanticsNode>[];
    node.visitChildren((child) {
      children.add(child);
      return true;
    });
    for (final child in children) {
      result += await _node(child, tester, image, bytes, renderView);
    }
    final text = data.label.isEmpty ? data.value : data.label;
    if (data.flagsCollection.scopesRoute ||
        text.trim().isEmpty ||
        skipLabels.contains(data.label)) {
      return result;
    }
    for (final element in find.text(text).hitTestable().evaluate()) {
      result += _element(
        node,
        element,
        image,
        bytes,
        renderView,
        slice: slices[text],
      );
    }
    return result;
  }

  Evaluation _element(
    SemanticsNode node,
    Element element,
    ui.Image image,
    ByteData bytes,
    RenderView renderView, {
    Rect? slice,
  }) {
    final box = element.renderObject;
    if (box is! RenderBox) {
      throw StateError('Unexpected renderObject type: $box');
    }
    // Elements are found by their text, and a screen can repeat a string (a
    // button's label and the status line that echoes it). The node that
    // really carries this element must be a judged one: a disabled control's
    // text is exempt, and must not be judged as another node's.
    for (RenderObject? r = box; r != null; r = r.parent) {
      final owner = r.debugSemantics;
      if (owner == null) continue;
      final disabled = owner.flagsCollection.isEnabled == ui.Tristate.isFalse;
      if (disabled || owner.flagsCollection.isHidden || owner.isInvisible) {
        return const Evaluation.pass();
      }
      break;
    }
    final global = box.getTransformTo(null);
    var sample = MatrixUtils.transformRect(global, box.paintBounds);
    if (slice != null) sample = sample.intersect(slice);

    // The semantics transform includes the root view's transform, which
    // `getTransformTo(null)` does not.
    final rootTransform = Matrix4.identity();
    renderView.applyPaintTransform(renderView.child!, rootTransform);
    rootTransform.multiply(global);
    final screenBounds = MatrixUtils.transformRect(
      rootTransform,
      box.paintBounds,
    );
    var nodeBounds = node.rect;
    for (SemanticsNode? n = node; n != null; n = n.parent) {
      final t = n.transform;
      if (t != null) nodeBounds = MatrixUtils.transformRect(t, nodeBounds);
    }
    final overlap = nodeBounds.intersect(screenBounds);
    if (overlap.width <= 0 || overlap.height <= 0) {
      // A different element with the same text, not this semantics node.
      return const Evaluation.pass();
    }

    final widget = element.widget;
    final rich = widget is Text ? widget.textSpan : null;
    if (widget is Text &&
        rich is TextSpan &&
        (rich.children?.isNotEmpty ?? false)) {
      final spans = _judgeSpans(
        widget,
        element,
        box,
        slice,
        image,
        bytes,
        node,
      );
      if (spans != null) return spans;
    }

    final double? fontSize;
    final bool bold;
    final Color? declared;
    if (widget is Text) {
      final style = widget.style;
      final effective = style == null || style.inherit
          ? DefaultTextStyle.of(element).style.merge(style)
          : style;
      final root = widget.textSpan?.style;
      final painted = root == null ? effective : effective.merge(root);
      bold = painted.fontWeight == FontWeight.bold;
      fontSize = painted.fontSize;
      declared = painted.color;
    } else if (widget is EditableText) {
      bold = widget.style.fontWeight == FontWeight.bold;
      fontSize = widget.style.fontSize;
      declared = widget.style.color;
    } else {
      throw StateError('Unexpected widget type: ${widget.runtimeType}');
    }

    return _judge(
      sample,
      image,
      bytes,
      node,
      skip: _caret(box, global),
      declared: declared,
      fontSize: fontSize,
      bold: bold,
    );
  }

  Evaluation _judge(
    Rect sample,
    ui.Image image,
    ByteData bytes,
    SemanticsNode node, {
    required Rect? skip,
    required Color? declared,
    required double? fontSize,
    required bool bold,
    String? span,
  }) {
    final pixels = _Pixels.sample(
      bytes,
      sample,
      image.width,
      image.height,
      skip: skip,
      declared: declared,
    );
    if (pixels == null) return const Evaluation.pass(); // off screen
    final ratio = pixels.contrast();
    final target = _target(fontSize, bold: bold);
    if (ratio - target >= _tolerance) return const Evaluation.pass();
    return Evaluation.fail(
      '$node:\n'
      '${span == null ? '' : 'The span "$span" is the one that fails.\n'}'
      'Expected contrast ratio of at least $target '
      'but found ${ratio.toStringAsFixed(2)} '
      'for a font size of $fontSize.\n'
      'The sampled colors were:\n'
      'page - ${pixels.page}, ink - ${pixels.ink}',
    );
  }

  /// Judges every span of a `Text.rich` by its own colour, size and weight,
  /// over the boxes that span paints, so the root style (or a neighbouring
  /// span that is readable) cannot vouch for it. Null when the paragraph
  /// cannot be found, which leaves the whole text to the caller.
  Evaluation? _judgeSpans(
    Text widget,
    Element element,
    RenderBox box,
    Rect? slice,
    ui.Image image,
    ByteData bytes,
    SemanticsNode node,
  ) {
    RenderParagraph? paragraph;
    void find(RenderObject o) {
      if (paragraph != null) return;
      if (o is RenderParagraph) {
        paragraph = o;
        return;
      }
      o.visitChildren(find);
    }

    find(box);
    final p = paragraph;
    final root = widget.textSpan;
    if (p == null || root == null) return null;
    final style = widget.style;
    final base = style == null || style.inherit
        ? DefaultTextStyle.of(element).style.merge(style)
        : style;
    final toScreen = p.getTransformTo(null);

    var result = const Evaluation.pass();
    var offset = 0;
    void walk(InlineSpan span, TextStyle parent) {
      final own = span.style;
      final effective = own == null ? parent : parent.merge(own);
      if (span is TextSpan) {
        final text = span.text;
        if (text != null) {
          final start = offset;
          offset += text.length;
          if (text.trim().isNotEmpty) {
            final boxes = p.getBoxesForSelection(
              TextSelection(baseOffset: start, extentOffset: offset),
            );
            Rect? rect;
            for (final b in boxes) {
              final r = b.toRect();
              rect = rect == null ? r : rect.expandToInclude(r);
            }
            if (rect != null) {
              var sample = MatrixUtils.transformRect(toScreen, rect);
              if (slice != null) sample = sample.intersect(slice);
              result += _judge(
                sample,
                image,
                bytes,
                node,
                skip: null,
                declared: effective.color,
                fontSize: effective.fontSize,
                bold: effective.fontWeight == FontWeight.bold,
                span: text.trim(),
              );
            }
          }
        }
        for (final child in span.children ?? const <InlineSpan>[]) {
          walk(child, effective);
        }
      } else {
        // A placeholder takes one position in the paragraph's text.
        offset += 1;
      }
    }

    walk(root, base);
    return result;
  }

  /// The caret of a focused field, in image pixels, or null. A cursor is
  /// painted in its own colour and blinks; it is not the text.
  Rect? _caret(RenderBox box, Matrix4 global) {
    RenderEditable? editable;
    void find(RenderObject o) {
      if (editable != null) return;
      if (o is RenderEditable) {
        editable = o;
        return;
      }
      o.visitChildren(find);
    }

    find(box);
    final e = editable;
    if (e == null || !e.hasFocus) return null;
    final selection = e.selection;
    if (selection == null || !selection.isValid) return null;
    final caret = e.getLocalRectForCaret(
      TextPosition(offset: selection.extentOffset),
    );
    final toScreen = e.getTransformTo(null);
    return MatrixUtils.transformRect(toScreen, caret).inflate(1);
  }

  double _target(double? fontSize, {required bool bold}) {
    final size = fontSize ?? _defaultFontSize;
    if ((bold && size >= _boldLargeSize) || size >= _largeSize) {
      return _largeRatio;
    }
    return _normalRatio;
  }
}

/// The page colour and the ink colour of one text box.
class _Pixels {
  const _Pixels(this.page, this.ink);

  final Color page;
  final Color ink;

  static _Pixels? sample(
    ByteData data,
    Rect box,
    int width,
    int height, {
    Rect? skip,
    Color? declared,
  }) {
    final clipped = box.intersect(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    );
    if (clipped.width <= 0 || clipped.height <= 0) return null;
    final left = clipped.left.floor();
    final right = clipped.right.ceil();
    final top = clipped.top.floor();
    final bottom = clipped.bottom.ceil();
    if (right <= left || bottom <= top) return null;

    final all = <int, int>{};
    for (var y = top; y < bottom; y++) {
      for (var x = left; x < right; x++) {
        if (skip != null && skip.contains(Offset(x + 0.5, y + 0.5))) continue;
        final rgba = data.getUint32((y * width + x) * 4);
        all.update(rgba, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    if (all.isEmpty) return null;

    // The declared colour as painted over the page; only an opaque colour can
    // be compared pixel by pixel.
    var page = _color(_mode(all));
    final declaredOpaque = declared != null && declared.a >= 0.999
        ? declared
        : null;
    if (declaredOpaque != null && _distance(page, declaredOpaque) <= _same) {
      // The text covers more of its box than the page does, so the commonest
      // colour is the ink: the page is the commonest colour that is not.
      final rest = <int, int>{
        for (final e in all.entries)
          if (_distance(_color(e.key), declaredOpaque) > _same) e.key: e.value,
      };
      if (rest.isNotEmpty) page = _color(_mode(rest));
    }
    final pageLuminance = page.computeLuminance();
    if (declared != null && declared.a < 0.999) {
      declared = Color.alphaBlend(declared, page);
    }
    if (declared != null) {
      final fromDeclared = _inkOnSegment(all, page, declared);
      if (fromDeclared != null) return _Pixels(page, fromDeclared);
    }

    // Pixels lighter than the page and pixels darker than it; the larger
    // side is the text.
    final lighter = <_Weighted>[];
    final darker = <_Weighted>[];
    var lighterCount = 0;
    var darkerCount = 0;
    for (final entry in all.entries) {
      final color = _color(entry.key);
      final luminance = color.computeLuminance();
      final ratio = _ratio(color, page);
      // A faint shadow or gradient is not a mark: it must not count as one.
      if (ratio < _visible) continue;
      final w = _Weighted(color, ratio, entry.value);
      if (luminance > pageLuminance) {
        lighter.add(w);
        lighterCount += entry.value;
      } else {
        darker.add(w);
        darkerCount += entry.value;
      }
    }
    // The side the text's declared colour lies on; when it says nothing (no
    // colour, or the same luminance as the page) the side with more pixels.
    var useLighter = lighterCount > darkerCount;
    if (declared != null) {
      final d = declared.computeLuminance() - pageLuminance;
      if (d.abs() > 1e-3) useLighter = d > 0;
    }
    final side = useLighter ? lighter : darker;
    final total = useLighter ? lighterCount : darkerCount;
    if (total == 0) return _Pixels(page, page);
    side.sort((a, b) => a.ratio.compareTo(b.ratio));
    final rank = ((total - 1) * _percentile).floor();
    var seen = 0;
    var ink = side.last.color;
    for (final w in side) {
      seen += w.count;
      if (seen > rank) {
        ink = w.color;
        break;
      }
    }
    return _Pixels(page, ink);
  }

  static const double _percentile = 0.9;

  /// Colours this close (RGB distance) are the same colour.
  static const double _same = 6;

  /// How far from the page-to-declared line a blend may sit, and how far past
  /// the declared colour (as a share of the distance to it) still counts.
  static const double _offLine = 28;
  static const double _pastDeclared = 1.15;

  static (double, double, double) _rgb(Color c) =>
      (c.r * 255, c.g * 255, c.b * 255);

  static double _distance(Color a, Color b) {
    final (ar, ag, ab) = _rgb(a);
    final (br, bg, bb) = _rgb(b);
    final dr = ar - br, dg = ag - bg, db = ab - bb;
    return _sqrt(dr * dr + dg * dg + db * db);
  }

  static double _sqrt(double v) => v <= 0 ? 0 : math.sqrt(v);

  /// The ink among the pixels that are blends of [page] towards [declared]
  /// (at the 90th percentile of their contrast with the page), or null when
  /// nothing painted is one.
  static Color? _inkOnSegment(Map<int, int> all, Color page, Color declared) {
    final (pr, pg, pb) = _rgb(page);
    final (dr, dg, db) = _rgb(declared);
    final vr = dr - pr, vg = dg - pg, vb = db - pb;
    final length2 = vr * vr + vg * vg + vb * vb;
    if (length2 < _same * _same) return null;
    final candidates = <_Weighted>[];
    var total = 0;
    for (final e in all.entries) {
      final c = _color(e.key);
      final (cr, cg, cb) = _rgb(c);
      final ur = cr - pr, ug = cg - pg, ub = cb - pb;
      final t = (ur * vr + ug * vg + ub * vb) / length2;
      if (t <= 0 || t > _pastDeclared) continue;
      final er = ur - t * vr, eg = ug - t * vg, eb = ub - t * vb;
      if (_sqrt(er * er + eg * eg + eb * eb) > _offLine) continue;
      final ratio = _ratio(c, page);
      if (ratio < _visible) continue;
      candidates.add(_Weighted(c, ratio, e.value));
      total += e.value;
    }
    if (total == 0) return null;
    candidates.sort((a, b) => a.ratio.compareTo(b.ratio));
    final rank = ((total - 1) * _percentile).floor();
    var seen = 0;
    for (final w in candidates) {
      seen += w.count;
      if (seen > rank) return w.color;
    }
    return candidates.last.color;
  }

  /// Below this ratio a pixel is indistinguishable from the page.
  static const double _visible = 1.1;

  double contrast() => _ratio(ink, page);

  static int _mode(Map<int, int> histogram) {
    var best = 0;
    var bestCount = -1;
    histogram.forEach((rgba, n) {
      if (n > bestCount) {
        best = rgba;
        bestCount = n;
      }
    });
    return best;
  }

  static Color _color(int rgba) =>
      Color((rgba << 24) | (rgba >> 8) & 0xFFFFFFFF);

  static double _ratio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final hi = la > lb ? la : lb;
    final lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }
}

class _Weighted {
  const _Weighted(this.color, this.ratio, this.count);

  final Color color;
  final double ratio;
  final int count;
}
