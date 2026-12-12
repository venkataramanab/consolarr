// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/design_system.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support/host.dart';

/// F11 follow-up: at large text a two-line title and a two-line subtitle are
/// taller than a small poster. The text must never be cut by the card's
/// rounded clip: the subtitle gives up lines first, then the title, and every
/// line shown is whole.
void main() {
  const title = 'An Example Movie With a Rather Long Title';
  const subtitle = 'Digital release in 14 days on every service';

  Widget card(HarnessVariant v, double width, {int lines = 2}) => hostApp(
    v,
    Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: width,
        child: PosterCard(
          title: title,
          subtitle: subtitle,
          subtitleMaxLines: lines,
        ),
      ),
    ),
    scroll: false,
  );

  void expectInside(WidgetTester tester, String reason) {
    final cardRect = tester.getRect(find.byType(PosterCard));
    final texts = find.descendant(
      of: find.byType(PosterCard),
      matching: find.byType(RichText),
    );
    expect(texts, findsWidgets, reason: reason);
    var lines = 0;
    for (final e in texts.evaluate()) {
      final p = e.renderObject! as RenderParagraph;
      final box = tester.getRect(find.byWidget(e.widget));
      expect(
        box.top,
        greaterThanOrEqualTo(cardRect.top),
        reason: 'text starts inside the card ($reason)',
      );
      expect(
        box.bottom,
        lessThanOrEqualTo(cardRect.bottom),
        reason: 'text ends inside the card ($reason)',
      );
      // What is drawn is whole lines: the paragraph is not squeezed.
      expect(
        p.size.height,
        moreOrLessEquals(p.getMaxIntrinsicHeight(p.size.width), epsilon: 1),
        reason: reason,
      );
      lines += _lines(p);
    }
    expect(lines, greaterThanOrEqualTo(1), reason: 'the title shows');
  }

  testWidgets('title and subtitle stay inside a small card at any text size', (
    tester,
  ) async {
    for (final width in [96.0, 120.0, 160.0]) {
      await pumpMatrix(
        tester,
        (v) => card(v, width),
        variants: harnessMatrix(
          sizes: const [Size(360, 800)],
          textScales: const [1.0, 1.3, 2.0, 3.0],
          locales: const [Locale('en'), Locale('ar')],
          brightnesses: const [Brightness.dark],
        ),
        verify: (v) async {
          expectInside(tester, '$width wide, $v');
          await expectAccessible(tester);
        },
      );
    }
  });

  testWidgets('with room, the subtitle keeps its two lines', (tester) async {
    const v = HarnessVariant(
      size: Size(360, 800),
      textScale: 1,
      locale: Locale('en'),
      brightness: Brightness.dark,
    );
    applyVariantView(tester, v);
    await tester.pumpWidget(card(v, 160));
    await tester.pumpAndSettle();
    final p = tester.renderObject<RenderParagraph>(find.text(subtitle));
    expect(_lines(p), 2);
    expectInside(tester, 'roomy');
  });
}

int _lines(RenderParagraph p) =>
    (p.size.height / p.preferredLineHeight).round();
