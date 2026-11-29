// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:test_harness/test_harness.dart';

import 'support.dart';

const _variant = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

Future<void> _pump(WidgetTester tester, Widget child) async {
  applyVariantView(tester, _variant);
  await tester.pumpWidget(harnessApp(_variant, Scaffold(body: child)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('accepts a 48dp, labelled button with readable text', (
    tester,
  ) async {
    await _pump(
      tester,
      Center(
        child: IconButton(
          tooltip: 'Add', // ignore: consolarr_no_ui_string -- test fixture
          onPressed: () {},
          icon: const Icon(Icons.add),
        ),
      ),
    );
    await expectTapTargets(tester);
    await expectLabeledTapTargets(tester);
  });

  testWidgets('rejects a tiny tap target', (tester) async {
    await _pump(
      tester,
      Center(
        child: Semantics(
          container: true,
          button: true,
          label: 'Tiny', // ignore: consolarr_no_ui_string -- test fixture
          onTap: () {},
          child: const SizedBox(width: 16, height: 16),
        ),
      ),
    );
    await expectTestFailure(() => expectTapTargets(tester));
  });

  testWidgets('rejects an unlabeled tap target', (tester) async {
    await _pump(
      tester,
      Center(
        child: IconButton(onPressed: () {}, icon: const Icon(Icons.add)),
      ),
    );
    await expectTestFailure(() => expectLabeledTapTargets(tester));
  });

  testWidgets('rejects low-contrast text', (tester) async {
    await _pump(
      tester,
      const ColoredBox(
        color: Color(0xFF777777),
        child: Center(
          child: Text(
            'Low contrast', // ignore: consolarr_no_ui_string -- fixture
            style: TextStyle(color: Color(0xFF7C7C7C), fontSize: 24),
          ),
        ),
      ),
    );
    await expectTestFailure(() => expectTextContrast(tester));
  });

  testWidgets('accepts high-contrast text', (tester) async {
    await _pump(
      tester,
      const ColoredBox(
        color: Color(0xFF000000),
        child: Center(
          child: Text(
            'Readable', // ignore: consolarr_no_ui_string -- fixture
            style: TextStyle(color: Color(0xFFFFFFFF), fontSize: 24),
          ),
        ),
      ),
    );
    await expectTextContrast(tester);
  });

  group('expectTextContrast(skipLabels)', () {
    const low = ColoredBox(
      color: Color(0xFF777777),
      child: Column(
        children: [
          Text(
            'Low contrast', // ignore: consolarr_no_ui_string -- fixture
            style: TextStyle(color: Color(0xFF7C7C7C), fontSize: 24),
          ),
          Text(
            'Also low', // ignore: consolarr_no_ui_string -- fixture
            style: TextStyle(color: Color(0xFF7C7C7C), fontSize: 24),
          ),
        ],
      ),
    );

    testWidgets('skips only the node whose label is named', (tester) async {
      await _pump(tester, low);
      // One named node is skipped, the other still fails.
      await expectTestFailure(
        () => expectTextContrast(tester, skipLabels: {'Low contrast'}),
      );
      // Both named: nothing left to fail.
      await expectTextContrast(
        tester,
        skipLabels: {'Low contrast', 'Also low'},
      );
    });

    testWidgets('an unrelated label skips nothing', (tester) async {
      await _pump(tester, low);
      await expectTestFailure(
        () => expectTextContrast(tester, skipLabels: {'Something else'}),
      );
    });
  });

  group('sampler: reads the glyph colour, not the anti-aliasing grey', () {
    const page = Color(0xFFF2F4F8);
    const ink = Color(0xFF1B1F26);
    const checking = 'Checking'; // ignore: consolarr_no_ui_string -- fixture
    // 12 px wrapped text: its strokes are about one pixel wide, so most inked
    // pixels are blends of ink and page. Judged by the glyph colour, not by
    // the commonest colour, it must still pass.
    const paragraph =
        'Opens the site in your browser with a short summary filled in. '
        'The full text is not put in the address: share the file first and '
        'attach it to the issue.'; // ignore: consolarr_no_ui_string -- fixture

    testWidgets('thin dark text on a light page passes', (tester) async {
      await _pump(
        tester,
        const ColoredBox(
          color: page,
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text(paragraph, style: TextStyle(color: ink, fontSize: 12)),
          ),
        ),
      );
      await expectTextContrast(tester);
    });

    testWidgets('a neighbour inside the old 4 px margin is not text', (
      tester,
    ) async {
      await _pump(
        tester,
        const ColoredBox(
          color: page,
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Checking', // ignore: consolarr_no_ui_string -- fixture
                  style: TextStyle(color: ink, fontSize: 12),
                ),
                SizedBox(height: 4),
                SizedBox(
                  width: 120,
                  height: 20,
                  child: ColoredBox(color: Color(0xFF008C8C)),
                ),
              ],
            ),
          ),
        ),
      );
      await expectTextContrast(tester);
    });

    testWidgets('a disabled control with the same text is not judged as the '
        'status line', (tester) async {
      // The status line repeats the button's label, and the status node's box
      // reaches over the button (as it does when a layout gives it spare
      // height). Matching by text and overlap alone judged the disabled
      // button's greyed (exempt) label as if it were the status line.
      await _pump(
        tester,
        ColoredBox(
          color: page,
          child: SizedBox(
            width: 300,
            height: 200,
            child: Stack(
              children: [
                Semantics(
                  liveRegion: true,
                  container: true,
                  child: const Align(
                    alignment: Alignment.bottomLeft,
                    child: Text(
                      checking,
                      style: TextStyle(color: ink, fontSize: 13),
                    ),
                  ),
                ),
                const Positioned(
                  top: 0,
                  left: 0,
                  child: OutlinedButton(onPressed: null, child: Text(checking)),
                ),
              ],
            ),
          ),
        ),
      );
      await expectTextContrast(tester);
    });

    testWidgets('an enabled control with the same text is still judged', (
      tester,
    ) async {
      await _pump(
        tester,
        ColoredBox(
          color: page,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () {},
                  child: const Text(
                    checking,
                    style: TextStyle(color: Color(0xFFB4B8C0), fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });

    testWidgets('thin text that really is low contrast still fails', (
      tester,
    ) async {
      await _pump(
        tester,
        const ColoredBox(
          color: page,
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              paragraph,
              style: TextStyle(color: Color(0xFFB4B8C0), fontSize: 12),
            ),
          ),
        ),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });
  });

  group('sampler: one stray dark pixel does not rescue grey text', () {
    // Grey text on a grey page is 1.23:1. Each case adds a little black over
    // the text box. Flutter's own guideline fails all of them; picking "the
    // colour farthest from the page" passed them on a single pixel.
    const page = Color(0xFF888888);
    const grey = Color(0xFF999999);
    const word =
        'Quiet words here'; // ignore: consolarr_no_ui_string -- fixture

    Widget onPage(Widget child) => ColoredBox(
      color: page,
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    );

    testWidgets('plain grey on grey fails', (tester) async {
      await _pump(
        tester,
        onPage(const Text(word, style: TextStyle(color: grey, fontSize: 24))),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });

    testWidgets('D: a black underline does not count as the text', (
      tester,
    ) async {
      await _pump(
        tester,
        onPage(
          const Text(
            word,
            style: TextStyle(
              color: grey,
              fontSize: 24,
              decoration: TextDecoration.underline,
              decorationColor: Color(0xFF000000),
            ),
          ),
        ),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });

    testWidgets('E: a black cursor does not count as the text', (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final controller = TextEditingController(text: word);
      addTearDown(controller.dispose);
      await _pump(
        tester,
        onPage(
          EditableText(
            controller: controller,
            focusNode: focus,
            autofocus: true,
            style: const TextStyle(color: grey, fontSize: 24),
            cursorColor: const Color(0xFF000000),
            backgroundCursorColor: const Color(0xFF000000),
            cursorOpacityAnimates: false,
            cursorWidth: 3,
          ),
        ),
      );
      await tester.pump();
      expect(focus.hasFocus, isTrue);
      await expectTestFailure(() => expectTextContrast(tester));
    });

    testWidgets('B: one black span in the text does not count', (tester) async {
      await _pump(
        tester,
        onPage(
          const Text.rich(
            TextSpan(
              style: TextStyle(color: grey, fontSize: 24),
              children: [
                TextSpan(text: 'Quiet words here'),
                TextSpan(
                  text: '.',
                  style: TextStyle(color: Color(0xFF000000)),
                ),
              ],
            ),
          ),
        ),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });

    testWidgets('C: a 1x1 black pixel over the text box does not count', (
      tester,
    ) async {
      await _pump(
        tester,
        onPage(
          const Stack(
            children: [
              Text(word, style: TextStyle(color: grey, fontSize: 24)),
              Positioned(
                left: 2,
                top: 2,
                child: SizedBox(
                  width: 1,
                  height: 1,
                  child: ColoredBox(color: Color(0xFF000000)),
                ),
              ),
            ],
          ),
        ),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });
  });

  group('sampler: dark text on a mid page is judged by its own colour', () {
    // #777 text on a #888 page is 1.23:1. A black mark under it, painted
    // beyond the text colour, is not the text however much of the box it
    // covers.
    const page = Color(0xFF888888);
    const dark = Color(0xFF777777);
    const word =
        'Quiet words here'; // ignore: consolarr_no_ui_string -- fixture

    Widget onPage(Widget child) => ColoredBox(
      color: page,
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    );

    testWidgets('plain dark text on that page fails', (tester) async {
      await _pump(
        tester,
        onPage(const Text(word, style: TextStyle(color: dark, fontSize: 24))),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });

    testWidgets('F: a black underline does not rescue dark text', (
      tester,
    ) async {
      await _pump(
        tester,
        onPage(
          const Text(
            word,
            style: TextStyle(
              color: dark,
              fontSize: 24,
              decoration: TextDecoration.underline,
              decorationColor: Color(0xFF000000),
              decorationThickness: 4,
            ),
          ),
        ),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });

    testWidgets('G: a black bar 3 px tall does not rescue dark text', (
      tester,
    ) async {
      await _pump(
        tester,
        onPage(
          const Stack(
            children: [
              Text(word, style: TextStyle(color: dark, fontSize: 24)),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 3,
                child: ColoredBox(color: Color(0xFF000000)),
              ),
            ],
          ),
        ),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });

    testWidgets('dark text with real contrast and a black underline passes', (
      tester,
    ) async {
      await _pump(
        tester,
        const ColoredBox(
          color: Color(0xFFF2F4F8),
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              word,
              style: TextStyle(
                color: Color(0xFF1B1F26),
                fontSize: 24,
                decoration: TextDecoration.underline,
                decorationColor: Color(0xFF000000),
              ),
            ),
          ),
        ),
      );
      await expectTextContrast(tester);
    });

    testWidgets('light text under an opacity is judged as painted', (
      tester,
    ) async {
      await _pump(
        tester,
        const ColoredBox(
          color: Color(0xFF202428),
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Opacity(
              opacity: 0.2,
              child: Text(
                word,
                style: TextStyle(color: Color(0xFFFFFFFF), fontSize: 24),
              ),
            ),
          ),
        ),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });
  });

  group('sampler: text that covers most of its box', () {
    // A heavy, tightly spaced word covers more of its box than the page does,
    // so the commonest colour is the ink and must not be taken for the page.
    const heavy = 'WWWWWW'; // ignore: consolarr_no_ui_string -- fixture
    TextStyle style(Color c, {bool underline = false}) => TextStyle(
      color: c,
      fontSize: 72,
      fontWeight: FontWeight.w900,
      letterSpacing: -24,
      height: 0.8,
      decoration: underline ? TextDecoration.underline : null,
      decorationColor: const Color(0xFF000000),
      decorationThickness: 6,
    );

    Widget onPage(Color page, Widget child) => ColoredBox(
      color: page,
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    );

    testWidgets('high contrast heavy text passes', (tester) async {
      await _pump(
        tester,
        onPage(
          const Color(0xFFF2F4F8),
          Text(heavy, style: style(const Color(0xFF1B1F26))),
        ),
      );
      await expectTextContrast(tester);
    });

    testWidgets('low contrast heavy text with a black underline fails', (
      tester,
    ) async {
      await _pump(
        tester,
        onPage(
          const Color(0xFF888888),
          Text(heavy, style: style(const Color(0xFF999999), underline: true)),
        ),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });
  });

  group('scrolled content', () {
    Widget list({bool bad = false, double pad = 12}) => ListView(
      children: [
        for (var i = 0; i < 40; i++)
          Padding(
            padding: EdgeInsets.symmetric(vertical: pad, horizontal: 16),
            child: Text(
              'Row $i', // ignore: consolarr_no_ui_string -- fixture
              style: TextStyle(
                fontSize: 24,
                color: bad && i == 30
                    ? const Color(0xFF3A3A3A)
                    : const Color(0xFFFFFFFF),
              ),
            ),
          ),
      ],
    );

    testWidgets('clippedLabels names the rows the viewport cuts', (
      tester,
    ) async {
      // No row padding, so the fold falls through a line of text (with the
      // padding it can fall in the gap between two rows and clip nothing).
      await _pump(tester, list(pad: 0));
      final handle = tester.ensureSemantics();
      await tester.pump();
      final clipped = clippedLabels(tester);
      handle.dispose();
      expect(clipped, isNotEmpty);
      expect(clipped, isNot(contains('Row 0')));
    });

    testWidgets('a bad row far below the fold is found while scrolling', (
      tester,
    ) async {
      await _pump(tester, list(bad: true));
      // Top of the list only: the bad row is not on screen, so this passes.
      await expectTextContrast(tester);
      await expectTestFailure(() => expectTextContrastWhileScrolling(tester));
    });

    // A label of [lines] lines of 60 px text (about 70 px each).
    Widget tall(int lines, {Color color = const Color(0xFFFFFFFF)}) => ListView(
      children: [
        const Text('Fine row', style: TextStyle(fontSize: 24)),
        Text(
          List.filled(
            lines,
            'Always cut',
          ).join('\n'), // ignore: consolarr_no_ui_string -- fixture
          style: TextStyle(fontSize: 60, color: color),
        ),
        const Text('Another fine row', style: TextStyle(fontSize: 24)),
      ],
    );

    testWidgets('a label that never fits is judged on its visible slice', (
      tester,
    ) async {
      // Taller than the 800 dp viewport, so no position shows all of it, but
      // most of it is visible at the best one: judged, not skipped.
      await _pump(tester, tall(16));
      await expectTextContrastWhileScrolling(tester);
    });

    testWidgets('a label that never fits is still judged: low contrast fails', (
      tester,
    ) async {
      // White page (the harness paints dark here), so this grey is invisible.
      await _pump(tester, tall(16, color: const Color(0xFF1A1A1A)));
      await expectTestFailure(() => expectTextContrastWhileScrolling(tester));
    });

    testWidgets('a label of which little is ever visible fails, naming it', (
      tester,
    ) async {
      await _pump(tester, tall(60));
      await expectTestFailure(
        () => expectTextContrastWhileScrolling(tester),
        message: contains('Always cut'),
      );
      // An explicit, named skip is still allowed.
      await expectTextContrastWhileScrolling(
        tester,
        skipLabels: {List.filled(60, 'Always cut').join('\n')},
      );
    });

    testWidgets('a good list passes while scrolling, clipped rows excepted', (
      tester,
    ) async {
      await _pump(tester, list());
      await expectTextContrastWhileScrolling(tester);
    });
  });

  group('expectTextContrast(Text.rich)', () {
    // Each span is judged by its own colour, not by the root style's. The
    // strings are not user-facing text: they are named constants.
    const lead = 'Name ';
    const one = 'grey one ';
    const two = 'grey two';
    const murk = 'murky';
    const plain = 'inherits ';

    const grey = Color(0xFF999999);
    const black = Color(0xFF000000);
    const white = Color(0xFFFFFFFF);

    Widget rich(
      Color page,
      Color root,
      List<InlineSpan> spans, {
      String? text,
    }) {
      return ColoredBox(
        color: page,
        child: Center(
          child: Text.rich(
            TextSpan(
              text: text,
              style: TextStyle(color: root, fontSize: 24),
              children: spans,
            ),
          ),
        ),
      );
    }

    TextSpan span(String text, Color color) => TextSpan(
      text: text,
      style: TextStyle(color: color),
    );

    testWidgets('a black root with grey spans on grey fails', (tester) async {
      await _pump(
        tester,
        rich(const Color(0xFF888888), black, [
          span(one, grey),
          span(two, grey),
        ]),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });

    testWidgets('black root text does not vouch for grey spans on grey', (
      tester,
    ) async {
      await _pump(
        tester,
        rich(const Color(0xFF888888), black, [
          span(one, grey),
          span(two, grey),
        ], text: lead),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });

    testWidgets('one low-contrast span among good ones fails', (tester) async {
      await _pump(
        tester,
        rich(black, white, [
          span(one, white),
          span(murk, const Color(0xFF222222)),
        ]),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });

    testWidgets('a good root with a low-contrast span override fails', (
      tester,
    ) async {
      await _pump(
        tester,
        rich(black, white, [
          const TextSpan(text: plain),
          span(murk, const Color(0xFF111111)),
        ]),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });

    testWidgets('a low-contrast nested span fails', (tester) async {
      await _pump(
        tester,
        rich(black, white, [
          TextSpan(
            style: const TextStyle(color: Color(0xFFEEEEEE)),
            children: [
              const TextSpan(text: plain),
              span(murk, const Color(0xFF1C1C1C)),
            ],
          ),
        ]),
      );
      await expectTestFailure(() => expectTextContrast(tester));
    });

    testWidgets('every span readable passes, whatever the root says', (
      tester,
    ) async {
      await _pump(
        tester,
        rich(black, black, [
          span(one, white),
          span(two, const Color(0xFFDDDDDD)),
        ]),
      );
      await expectTextContrast(tester);
    });

    testWidgets('a plain readable Text.rich still passes', (tester) async {
      await _pump(
        tester,
        rich(black, white, [
          const TextSpan(text: plain),
          const TextSpan(
            text: two,
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
        ]),
      );
      await expectTextContrast(tester);
    });
  });
}
