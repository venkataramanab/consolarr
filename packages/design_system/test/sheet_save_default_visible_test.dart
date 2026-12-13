// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support/host.dart';

// F16: on a short screen "Save as default" sat under the Apply footer with
// only 23 to 24 dp showing. Scrolled to the end, the whole switch row is
// above the footer, at least 48 dp tall, and can be tapped.

/// Bottom system insets of a gesture-navigation phone.
const _bottomBar = 24.0;
const _gestureZone = 32.0;

const _prompt = DiscardPrompt(
  title: 'Discard changes?',
  message: 'Your choices were not applied.',
  discardLabel: 'Discard',
  keepEditingLabel: 'Keep editing',
);

void _insets(WidgetTester tester) {
  tester.view
    ..viewPadding = const FakeViewPadding(bottom: _bottomBar)
    ..padding = const FakeViewPadding(bottom: _bottomBar)
    ..systemGestureInsets = const FakeViewPadding(bottom: _gestureZone);
  addTearDown(tester.view.resetViewPadding);
  addTearDown(tester.view.resetPadding);
  addTearDown(tester.view.resetSystemGestureInsets);
}

final _sortOptions = [
  for (var i = 0; i < 10; i++) SortOption(key: i, label: 'Sort key $i'),
];

Widget _sort({
  required ScrollController controller,
  void Function(int, bool, bool)? onApply,
  DiscardPrompt? prompt = _prompt,
  String applyLabel = 'Apply',
}) => SortSheet<int>(
  title: 'Sort',
  options: _sortOptions,
  selected: 0,
  ascending: true,
  ascendingLabel: 'Ascending',
  descendingLabel: 'Descending',
  saveAsDefaultLabel: 'Save as default',
  applyLabel: applyLabel,
  onApply: onApply ?? (_, _, _) {},
  scrollController: controller,
  discardPrompt: prompt,
);

Widget _filter({
  required ScrollController controller,
  void Function(FilterSelection, bool)? onApply,
}) => FilterSheet(
  title: 'Filter',
  sections: [
    FilterSection(
      id: 'a',
      label: 'Section A',
      chips: [
        for (var i = 0; i < 12; i++) FilterChoice(id: '$i', label: 'Chip $i'),
      ],
    ),
    const FilterSection(
      id: 'b',
      label: 'Section B',
      chips: [FilterChoice(id: 'x', label: 'Chip X')],
    ),
  ],
  activeCount: 0,
  clearAllLabel: 'Clear all',
  saveAsDefaultLabel: 'Save as default',
  applyLabel: 'Apply',
  onApply: onApply ?? (_, _) {},
  onClear: () {},
  scrollController: controller,
  discardPrompt: _prompt,
);

Future<void> _open(
  WidgetTester tester,
  HarnessVariant v,
  Widget Function(ScrollController) body, {
  bool insets = true,
  A11yVariant a11y = A11yVariant.normal,
}) async {
  applyVariantView(tester, v);
  if (insets) _insets(tester);
  await tester.pumpWidget(
    hostApp(
      v,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showGlassSheet<void>(
            context: context,
            title: 'Sheet',
            closeLabel: 'Close',
            scrollBuilder: (context, controller) => body(controller),
          ),
          child: const Text('open'),
        ),
      ),
      scroll: false,
      a11y: a11y,
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Finder get _apply => find.byType(FilledButton);

/// The running test's tester, for helpers declared outside it.
late WidgetTester tester_;

void _expectApplyUsable(WidgetTester tester, Size size, {String? reason}) {
  expect(_apply, findsOneWidget, reason: reason);
  final rect = tester.getRect(_apply);
  expect(rect.top, greaterThanOrEqualTo(0), reason: reason);
  expect(
    rect.bottom,
    lessThanOrEqualTo(size.height - _gestureZone),
    reason: 'Apply must sit above the gesture zone ($reason)',
  );
  expect(_apply.hitTestable(), findsOneWidget, reason: reason);
}

const _short = [
  HarnessVariant(
    size: Size(640, 360),
    textScale: 1,
    locale: Locale('en'),
    brightness: Brightness.dark,
  ),
  // Landscape with large text: the shortest viewport the footer must clear.
  HarnessVariant(
    size: Size(640, 360),
    textScale: 2,
    locale: Locale('en'),
    brightness: Brightness.dark,
  ),
  HarnessVariant(
    size: Size(320, 568),
    textScale: 2,
    locale: Locale('en'),
    brightness: Brightness.dark,
  ),
  HarnessVariant(
    size: Size(360, 640),
    textScale: 1,
    locale: Locale('ar'),
    brightness: Brightness.light,
  ),
];

/// Scrolls the sheet body to its end.
Future<void> _toEnd(WidgetTester tester) async {
  final body = find.byType(SingleChildScrollView).last;
  for (var i = 0; i < 12; i++) {
    await tester.drag(body, const Offset(0, -300));
    await tester.pumpAndSettle();
  }
}

void _expectSwitchClear(WidgetTester tester, String reason) {
  final row = find.byType(SwitchRow);
  expect(row, findsOneWidget, reason: reason);
  final rect = tester.getRect(row);
  final footer = tester.getRect(
    find.ancestor(of: _apply, matching: find.byType(DecoratedBox)).first,
  );
  expect(rect.height, greaterThanOrEqualTo(48), reason: reason);
  expect(
    rect.bottom,
    lessThanOrEqualTo(footer.top),
    reason: 'the switch row ends above the footer ($reason)',
  );
  expect(rect.top, greaterThanOrEqualTo(0), reason: reason);
  // The row takes the tap; its switch ignores pointers.
  expect(row.hitTestable(), findsOneWidget, reason: reason);
}

void main() {
  for (final v in _short) {
    testWidgets('sort: "Save as default" clears the footer (${v.label})', (
      tester,
    ) async {
      await _open(tester, v, (c) => _sort(controller: c));
      await _toEnd(tester);
      _expectSwitchClear(tester, v.label);
      _expectApplyUsable(tester, v.size, reason: v.label);
      await expectAccessible(tester);
      await tester.tap(find.byType(SwitchRow));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    });

    testWidgets('filter: "Save as default" clears the footer (${v.label})', (
      tester,
    ) async {
      await _open(tester, v, (c) => _filter(controller: c));
      await _toEnd(tester);
      _expectSwitchClear(tester, v.label);
      _expectApplyUsable(tester, v.size, reason: v.label);
      await expectAccessible(tester);
    });
  }

  testWidgets('the footer height is measured at the text size: a pinned '
      'footer always leaves at least two rows of list above it', (
    tester,
  ) async {
    // Wraps to several lines at large text, so the footer is far taller
    // than one touch target.
    const label = 'Apply the chosen sort order to the whole library';
    var pinnedSeen = false;
    var scrollingSeen = false;
    for (final scale in [2.0, 3.0]) {
      for (var height = 420.0; height <= 900; height += 40) {
        final v = HarnessVariant(
          size: Size(320, height),
          textScale: scale,
          locale: const Locale('en'),
          brightness: Brightness.dark,
        );
        final reason = '${v.label} at ${height.round()} dp';
        await _open(tester, v, (c) => _sort(controller: c, applyLabel: label));
        final pinned = find
            .ancestor(of: _apply, matching: find.byType(SingleChildScrollView))
            .evaluate()
            .isEmpty;
        if (pinned) {
          pinnedSeen = true;
          final list = tester.getRect(find.byType(SingleChildScrollView).last);
          expect(
            list.height,
            greaterThanOrEqualTo(2 * 48),
            reason: 'two rows of list above the pinned footer ($reason)',
          );
        } else {
          scrollingSeen = true;
          await _toEnd(tester);
        }
        _expectApplyUsable(tester, v.size, reason: reason);
        // Close the sheet before the next size.
        await tester.pumpWidget(const SizedBox());
      }
    }
    expect(pinnedSeen && scrollingSeen, isTrue, reason: 'both layouts met');
  });

  group('dragging the sheet across the pinned-footer height', () {
    const variants = [
      HarnessVariant(
        size: Size(360, 640),
        textScale: 2,
        locale: Locale('en'),
        brightness: Brightness.dark,
      ),
      HarnessVariant(
        size: Size(360, 800),
        textScale: 2,
        locale: Locale('ar'),
        brightness: Brightness.light,
      ),
      HarnessVariant(
        size: Size(960, 600),
        textScale: 1.3,
        locale: Locale('en'),
        brightness: Brightness.dark,
      ),
    ];
    final sheets = <(String, Widget Function(ScrollController), Type)>[
      ('sort', (c) => _sort(controller: c), SortSheet<int>),
      ('filter', (c) => _filter(controller: c), FilterSheet),
    ];
    const motion = A11yVariant('motion', reduceMotion: false);
    final handle = find.byKey(const ValueKey('glass-sheet-handle'));

    Finder body(Type sheet) => find
        .descendant(of: find.byType(sheet), matching: find.byType(Scrollable))
        .first;
    bool pinned() => find
        .ancestor(of: _apply, matching: find.byType(SingleChildScrollView))
        .evaluate()
        .isEmpty;
    double top(Type sheet) => tester_.getTopLeft(find.byType(sheet)).dy;

    for (final v in variants) {
      for (final (name, build, type) in sheets) {
        testWidgets('$name, body drag: one scroll view, and the sheet follows '
            'the finger on both sides of the crossing (${v.label})', (
          tester,
        ) async {
          tester_ = tester;
          await _open(tester, v, build);
          expect(pinned(), isTrue, reason: 'pinned at first');
          final original = tester.state<ScrollableState>(body(type));
          final gesture = await tester.startGesture(
            tester.getCenter(body(type)),
          );
          // Past the touch slop first: from then on the sheet follows.
          await gesture.moveBy(const Offset(0, 30));
          await tester.pump();
          var crossedAt = -1;
          for (var i = 0; i < 40; i++) {
            final before = top(type);
            await gesture.moveBy(const Offset(0, 8));
            await tester.pump();
            expect(
              identical(tester.state<ScrollableState>(body(type)), original),
              isTrue,
              reason: 'the scroll view is kept (step $i)',
            );
            expect(
              top(type) - before,
              moreOrLessEquals(8, epsilon: 0.5),
              reason: 'the sheet follows the finger (step $i)',
            );
            if (crossedAt < 0 && !pinned()) crossedAt = i;
            // A few steps past the crossing, then stop before it closes.
            if (crossedAt >= 0 && i >= crossedAt + 3) break;
          }
          expect(crossedAt, greaterThanOrEqualTo(0), reason: 'crossed');
          await gesture.up();
          await tester.pumpAndSettle();
        });

        testWidgets('$name, handle drag with the list scrolled: the scroll '
            'view and its offset are kept (${v.label})', (tester) async {
          tester_ = tester;
          await _open(tester, v, build);
          expect(pinned(), isTrue, reason: 'pinned at first');
          final scrollable = tester.state<ScrollableState>(body(type));
          scrollable.position.jumpTo(scrollable.position.maxScrollExtent / 2);
          await tester.pump();
          final offset = scrollable.position.pixels;
          expect(offset, greaterThan(0), reason: 'the list is scrolled');
          final gesture = await tester.startGesture(tester.getCenter(handle));
          var crossed = false;
          for (var i = 0; i < 40 && !crossed; i++) {
            await gesture.moveBy(const Offset(0, 8));
            await tester.pump();
            final now = tester.state<ScrollableState>(body(type));
            expect(identical(now, scrollable), isTrue, reason: 'step $i');
            expect(
              now.position.pixels,
              moreOrLessEquals(offset, epsilon: 0.5),
              reason: 'the offset is kept (step $i)',
            );
            crossed = !pinned();
          }
          expect(crossed, isTrue, reason: 'crossed');
          await gesture.up();
          await tester.pumpAndSettle();
        });

        testWidgets('$name, motion on: a fling back up animates the sheet '
            'open through the crossing, keeping the scroll view and the '
            "Apply button's focus (${v.label})", (tester) async {
          tester_ = tester;
          await _open(tester, v, build, a11y: motion);
          expect(pinned(), isTrue, reason: 'pinned at first');
          final scrollable = tester.state<ScrollableState>(body(type));
          // Keyboard focus on Apply.
          Focus.of(tester.element(find.text('Apply'))).requestFocus();
          await tester.pump();
          bool applyFocused() =>
              Focus.of(tester.element(find.text('Apply'))).hasFocus;
          expect(applyFocused(), isTrue);
          final gesture = await tester.startGesture(tester.getCenter(handle));
          for (var i = 0; i < 40 && pinned(); i++) {
            await gesture.moveBy(const Offset(0, 8));
            await tester.pump();
          }
          expect(pinned(), isFalse, reason: 'crossed down');
          expect(applyFocused(), isTrue, reason: 'focus kept going down');
          // A quick upward flick: the sheet animates to full height.
          for (var i = 0; i < 4; i++) {
            await gesture.moveBy(const Offset(0, -20));
            await tester.pump(const Duration(milliseconds: 8));
          }
          await gesture.up();
          var frames = 0;
          while (tester.binding.hasScheduledFrame && frames < 120) {
            await tester.pump(const Duration(milliseconds: 16));
            frames++;
            expect(
              identical(tester.state<ScrollableState>(body(type)), scrollable),
              isTrue,
              reason: 'the scroll view is kept (frame $frames)',
            );
          }
          expect(frames, greaterThan(1), reason: 'it animated');
          expect(pinned(), isTrue, reason: 'pinned again once open');
          expect(applyFocused(), isTrue, reason: 'focus kept going up');
        });
      }
    }
  });

  group('goldens', () {
    final landscape = _short.first;
    testWidgets('sort sheet, landscape, scrolled to the end', (tester) async {
      await _open(tester, landscape, (c) => _sort(controller: c));
      await _toEnd(tester);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/sort_sheet_landscape_end_dark_en.png'),
      );
    });

    testWidgets('filter sheet, landscape, scrolled to the end', (tester) async {
      await _open(tester, landscape, (c) => _filter(controller: c));
      await _toEnd(tester);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/filter_sheet_landscape_end_dark_en.png'),
      );
    });
  });
}
