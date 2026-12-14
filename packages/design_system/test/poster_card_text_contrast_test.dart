// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/design_system.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support/host.dart';

/// The poster's title and subtitle sit on its artwork, which can be any
/// colour. Every line must keep 4.5:1 against the scrim over the worst
/// artwork for the theme (white under the dark theme, black under the light
/// one), including tall text at a large size, which reaches far up the card.
///
/// The card's text is excluded from semantics (the card reads as one label),
/// so the semantics-based contrast guideline cannot see it: the scrim is read
/// from the card's gradients instead.
void main() {
  const title = 'An Example Movie With a Rather Long Title';
  const subtitle = 'Digital release in 14 days on every service';

  /// The scrim's opacity at [y] (screen coordinates), from every fill and
  /// vertical gradient drawn over the artwork, composited. A box covers
  /// `[top, bottom)`: at a box's bottom edge the next one has taken over.
  double scrimAt(WidgetTester tester, double y) {
    var clear = 1.0;
    final boxes = find.descendant(
      of: find.byType(PosterCard),
      matching: find.byType(DecoratedBox),
    );
    for (final e in boxes.evaluate()) {
      final decoration = (e.widget as DecoratedBox).decoration;
      if (decoration is! BoxDecoration) continue;
      final rect = tester.getRect(find.byWidget(e.widget));
      if (y < rect.top || y >= rect.bottom) continue;
      final fill = decoration.color;
      if (fill != null) clear *= 1 - fill.a;
      final gradient = decoration.gradient;
      if (gradient is! LinearGradient) continue;
      final begin = gradient.begin.resolve(TextDirection.ltr);
      final end = gradient.end.resolve(TextDirection.ltr);
      final y0 = rect.top + (begin.y + 1) / 2 * rect.height;
      final y1 = rect.top + (end.y + 1) / 2 * rect.height;
      final t = ((y - y0) / (y1 - y0)).clamp(0.0, 1.0);
      final stops =
          gradient.stops ??
          [
            for (var i = 0; i < gradient.colors.length; i++)
              i / (gradient.colors.length - 1),
          ];
      var alpha = gradient.colors.last.a;
      for (var i = 1; i < stops.length; i++) {
        if (t <= stops[i]) {
          final span = stops[i] - stops[i - 1];
          final f = span == 0 ? 1.0 : (t - stops[i - 1]) / span;
          alpha =
              gradient.colors[i - 1].a +
              (gradient.colors[i].a - gradient.colors[i - 1].a) * f;
          break;
        }
      }
      clear *= 1 - alpha;
    }
    return 1 - clear;
  }

  testWidgets('every line of text keeps 4.5:1 over the worst artwork', (
    tester,
  ) async {
    for (final width in [96.0, 120.0, 160.0]) {
      await pumpMatrix(
        tester,
        (v) => hostApp(
          v,
          Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: width,
              child: const PosterCard(title: title, subtitle: subtitle),
            ),
          ),
          scroll: false,
        ),
        variants: harnessMatrix(
          sizes: const [Size(360, 800)],
          textScales: const [1.0, 2.0, 3.0],
          locales: const [Locale('en')],
        ),
        verify: (v) async {
          final roles = tester.element(find.byType(PosterCard)).roles;
          final worst = v.brightness == Brightness.dark
              ? const Color(0xFFFFFFFF)
              : const Color(0xFF000000);
          for (final (text, color) in [
            (title, roles.textPrimary),
            (subtitle, roles.textSecondary),
          ]) {
            final found = find.text(text);
            if (found.evaluate().isEmpty) continue;
            // Every laid-out line, sampled just inside its top (the
            // weakest point of the scrim behind it) and at its middle.
            final paragraph = tester.renderObject<RenderParagraph>(found);
            final lines = paragraph.getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: text.length),
            );
            expect(lines, isNotEmpty, reason: text);
            for (final line in lines) {
              final box = line.toRect();
              for (final local in [box.top + 0.5, box.center.dy]) {
                final y = paragraph
                    .localToGlobal(Offset(box.center.dx, local))
                    .dy;
                final a = scrimAt(tester, y);
                final behind = Color.lerp(worst, roles.page, a)!;
                expect(
                  contrastRatio(color, behind),
                  greaterThanOrEqualTo(4.5),
                  reason:
                      '"$text" at width ${width.round()} ($v): scrim '
                      '${a.toStringAsFixed(3)} at y ${y.toStringAsFixed(1)}',
                );
              }
            }
          }
        },
      );
    }
  });
}
