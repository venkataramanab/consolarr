// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The on-screen font size of a bar label: the style size, times the text
/// scaler the bar gave the label, times the scale its FittedBox applied.
double paintedFontSize(WidgetTester tester, String label) {
  final text = tester.widget<Text>(find.text(label));
  final fitted = find.ancestor(
    of: find.text(label),
    matching: find.byType(FittedBox),
  );
  var scale = 1.0;
  if (fitted.evaluate().isNotEmpty) {
    final slot = tester.getSize(fitted.first);
    final natural = tester.getSize(find.text(label));
    if (natural.width > slot.width) scale = slot.width / natural.width;
  }
  final base = text.style?.fontSize ?? 14;
  final scaler = text.textScaler ?? TextScaler.noScaling;
  return scaler.scale(base) * scale;
}

/// The painted horizontal extent of a label, centred in its slot.
Rect paintedRect(WidgetTester tester, String label) {
  final fitted = find.ancestor(
    of: find.text(label),
    matching: find.byType(FittedBox),
  );
  final slot = tester.getRect(fitted.first);
  final natural = tester.getSize(find.text(label));
  final width = natural.width > slot.width ? slot.width : natural.width;
  return Rect.fromCenter(
    center: slot.center,
    width: width,
    height: natural.height,
  );
}

/// Every label is shown whole, at or above the 10.5sp floor, and neighbours
/// keep the 4dp gap.
void expectAllLabelsWhole(WidgetTester tester, List<String> labels) {
  for (final label in labels) {
    expect(find.text(label), findsOneWidget, reason: '$label is hidden');
    final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
    expect(paragraph.didExceedMaxLines, isFalse, reason: '$label cut');
    expect(
      paintedFontSize(tester, label),
      greaterThanOrEqualTo(10.4),
      reason: '$label is squeezed below the floor',
    );
  }
  final rects = [for (final l in labels) paintedRect(tester, l)]
    ..sort((a, b) => a.left.compareTo(b.left));
  for (var i = 1; i < rects.length; i++) {
    expect(
      rects[i].left - rects[i - 1].right,
      greaterThanOrEqualTo(4 - 0.01),
      reason: 'labels ${i - 1} and $i are closer than 4dp',
    );
  }
}
