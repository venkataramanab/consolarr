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

/// A fling sent as [WidgetController.flingFrom] sends one, timestamped so
/// the release velocity is real, but frame by frame with [check] after each:
/// first a slow drag by [down] (one 8 dp step every 50 ms, then a 300 ms
/// hold so nothing of it counts as velocity), then a fling by [fling] at
/// [speed] dp/s, then every frame of the settle once the finger lifts.
/// Returns how many frames ran after the lift.
Future<int> _checkedFling(
  WidgetTester tester,
  Offset start, {
  required double down,
  required Offset fling,
  required double speed,
  required void Function(String at) check,
}) async {
  const frame = Duration(milliseconds: 16);
  var t = Duration.zero;
  var at = start;
  final gesture = await tester.createGesture();
  await gesture.down(at, timeStamp: t);
  await tester.pump();
  // Past the touch slop at once, then the slow part.
  at += const Offset(0, 30);
  t += const Duration(milliseconds: 50);
  await gesture.moveTo(at, timeStamp: t);
  await tester.pump(const Duration(milliseconds: 50));
  check('slop');
  for (var moved = 0.0, i = 0; moved < down; moved += 8, i++) {
    at += const Offset(0, 8);
    t += const Duration(milliseconds: 50);
    await gesture.moveTo(at, timeStamp: t);
    await tester.pump(const Duration(milliseconds: 50));
    check('down $i');
  }
  t += const Duration(milliseconds: 300);
  await tester.pump(const Duration(milliseconds: 300));
  check('hold');
  // The fling: 50 moves, as flingFrom sends them.
  const moves = 50;
  final step = Duration(
    microseconds: (1e6 * fling.distance / (moves * speed)).round(),
  );
  var sincePump = Duration.zero;
  for (var i = 1; i <= moves; i++) {
    at += fling / moves.toDouble();
    t += step;
    sincePump += step;
    await gesture.moveTo(at, timeStamp: t);
    if (sincePump >= frame) {
      await tester.pump(sincePump);
      sincePump = Duration.zero;
      check('fling move $i');
    }
  }
  await gesture.up(timeStamp: t);
  var frames = 0;
  do {
    await tester.pump(frame);
    frames++;
    check('settle frame $frames');
  } while (tester.binding.hasScheduledFrame && frames < 240);
  return frames;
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
    // The sheet opens at its peek detent (half the height) and closes at
    // half of that. A drag goes at most this share of the height below the
    // peek, well above the close; and a slow release snaps back to the peek
    // only within the smaller share (nearer the peek than the close).
    const dragShare = 0.2;
    const snapBackShare = 0.12;
    double height() =>
        tester_.view.physicalSize.height / tester_.view.devicePixelRatio;
    bool applyFocused() =>
        Focus.of(tester_.element(find.text('Apply'))).hasFocus;
    Future<void> focusApply() async {
      Focus.of(tester_.element(find.text('Apply'))).requestFocus();
      await tester_.pump();
      expect(applyFocused(), isTrue, reason: 'Apply has keyboard focus');
    }

    /// What must hold on every frame of a drag or fling: no layout error,
    /// the same scroll view at the same offset (or its new end, when the
    /// sheet grows and the list has less to scroll), Apply focused, and, while
    /// pinned, the footer under the list, inside the sheet, above the
    /// gesture zone and hit-testable.
    void expectFrame(
      Type sheet,
      ScrollableState scrollable,
      double offset,
      String at,
    ) {
      final t = tester_;
      expect(t.takeException(), isNull, reason: 'no error ($at)');
      final now = t.state<ScrollableState>(body(sheet));
      expect(identical(now, scrollable), isTrue, reason: 'scroll view ($at)');
      final position = now.position;
      expect(
        position.pixels,
        moreOrLessEquals(
          offset.clamp(0, position.maxScrollExtent),
          epsilon: 0.5,
        ),
        reason: 'scroll position kept ($at)',
      );
      expect(applyFocused(), isTrue, reason: 'Apply keeps focus ($at)');
      expect(_apply, findsOneWidget, reason: at);
      if (!pinned()) return;
      final list = t.getRect(body(sheet));
      final apply = t.getRect(_apply);
      final frame = t.getRect(find.byType(sheet));
      final screen = t.view.physicalSize / t.view.devicePixelRatio;
      expect(apply.top, greaterThanOrEqualTo(list.bottom - 0.5), reason: at);
      expect(apply.bottom, lessThanOrEqualTo(frame.bottom + 0.5), reason: at);
      expect(
        apply.bottom,
        lessThanOrEqualTo(screen.height - _gestureZone + 0.5),
        reason: 'above the gesture zone ($at)',
      );
      expect(_apply.hitTestable(), findsOneWidget, reason: at);
    }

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
          expect(original.position.pixels, 0, reason: 'the list is at top');
          await focusApply();
          final start = top(type);
          // Timestamped like real touches, 16 ms apart, so the release
          // velocity is what the finger did.
          var t = Duration.zero;
          const tick = Duration(milliseconds: 16);
          final gesture = await tester.startGesture(
            tester.getCenter(body(type)),
          );
          // Past the touch slop first: from then on the sheet follows.
          await gesture.moveBy(const Offset(0, 30), timeStamp: t += tick);
          await tester.pump();
          var crossedAt = -1;
          for (var i = 0; i < 40; i++) {
            final before = top(type);
            await gesture.moveBy(const Offset(0, 8), timeStamp: t += tick);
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
            expectFrame(type, original, 0, 'step $i');
            if (crossedAt < 0 && !pinned()) crossedAt = i;
            // A few steps past the crossing, well above the close.
            final last = top(type) - start + 8 > height() * dragShare;
            if (crossedAt >= 0 && (i >= crossedAt + 3 || last)) break;
            expect(last, isFalse, reason: 'crossed above the close');
          }
          expect(crossedAt, greaterThanOrEqualTo(0), reason: 'crossed');
          // Back up near enough to the peek that letting go snaps back (on
          // a tall screen the crossing itself is too far down for that).
          for (var i = 0; top(type) - start > height() * snapBackShare; i++) {
            final before = top(type);
            await gesture.moveBy(const Offset(0, -8), timeStamp: t += tick);
            await tester.pump();
            expect(
              top(type) - before,
              moreOrLessEquals(-8, epsilon: 0.5),
              reason: 'the sheet follows the finger back up (step $i)',
            );
            expectFrame(type, original, 0, 'back up $i');
          }
          // Still: no velocity left when the finger lifts.
          await tester.pump(const Duration(milliseconds: 300));
          expectFrame(type, original, 0, 'hold');
          // Let go: the sheet snaps back open, checked on every frame.
          await gesture.up(timeStamp: t += const Duration(milliseconds: 300));
          var frames = 0;
          do {
            await tester.pump(const Duration(milliseconds: 16));
            frames++;
            expectFrame(type, original, 0, 'snap-back frame $frames');
          } while (tester.binding.hasScheduledFrame && frames < 240);
          expect(pinned(), isTrue, reason: 'snapped back open');
          _expectApplyUsable(tester, v.size, reason: 'after the snap-back');
        });

        testWidgets('$name, timed body fling up from below the crossing: '
            'the sheet opens and every frame keeps the layout, the scroll '
            "position and Apply's focus (${v.label})", (tester) async {
          tester_ = tester;
          await _open(tester, v, build, a11y: motion);
          expect(pinned(), isTrue, reason: 'pinned at first');
          final scrollable = tester.state<ScrollableState>(body(type));
          expect(scrollable.position.pixels, 0, reason: 'the list is at top');
          await focusApply();
          final full = top(type); // the peek detent
          var crossed = false;
          final frames = await _checkedFling(
            tester,
            tester.getCenter(body(type)),
            // The slop's 30 dp plus this: past the crossing, above the close.
            down: height() * dragShare - 30,
            // Up by less than the way down: the release, not the finger,
            // takes the sheet the rest of the way.
            fling: Offset(0, -height() * dragShare * 0.75),
            speed: 1500,
            check: (at) {
              expectFrame(type, scrollable, 0, at);
              if (at == 'hold') {
                crossed = !pinned();
                expect(top(type), greaterThan(full), reason: 'moved down');
              }
            },
          );
          expect(crossed, isTrue, reason: 'below the crossing at the hold');
          expect(frames, greaterThan(1), reason: 'the release animated');
          expect(
            top(type),
            lessThanOrEqualTo(full + 0.5),
            reason: 'open at least to the detent it started at',
          );
          expect(pinned(), isTrue, reason: 'pinned again once open');
          _expectApplyUsable(tester, v.size, reason: 'after the fling');
        });

        testWidgets('$name, handle fling up with the list scrolled: the '
            'sheet animates open and every frame keeps the layout, the '
            "scroll position and Apply's focus (${v.label})", (tester) async {
          tester_ = tester;
          await _open(tester, v, build, a11y: motion);
          expect(pinned(), isTrue, reason: 'pinned at first');
          final scrollable = tester.state<ScrollableState>(body(type));
          scrollable.position.jumpTo(scrollable.position.maxScrollExtent / 2);
          await tester.pump();
          final offset = scrollable.position.pixels;
          expect(offset, greaterThan(0), reason: 'the list is scrolled');
          await focusApply();
          final full = top(type); // the peek detent
          var crossed = false;
          final frames = await _checkedFling(
            tester,
            tester.getCenter(handle),
            down: height() * dragShare - 30,
            fling: Offset(0, -height() * dragShare * 0.75),
            speed: 1500,
            check: (at) {
              expectFrame(type, scrollable, offset, at);
              if (at == 'hold') crossed = !pinned();
            },
          );
          expect(crossed, isTrue, reason: 'below the crossing at the hold');
          expect(frames, greaterThan(1), reason: 'the release animated');
          // A fling up on the handle opens the sheet fully, past the peek.
          expect(top(type), lessThan(full - 8), reason: 'opened fully');
          expect(pinned(), isTrue, reason: 'pinned again once open');
          _expectApplyUsable(tester, v.size, reason: 'after the fling');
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
