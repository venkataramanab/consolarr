// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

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
  GlassSheetDetents detents = const GlassSheetDetents(),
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
            detents: detents,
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

/// A fling sent much as [WidgetController.flingFrom] sends one, timestamped
/// so the release velocity is real, but frame by frame with [check] after each.
/// First a slow drag down, one 8 dp step every 50 ms, until [deepEnough];
/// then a 300 ms hold, so none of it counts as velocity; then a fling by
/// [fling] at [speed] dp/s. `check('release')` runs on the frame just before
/// the finger lifts, then [check] runs on every frame of the settle. Returns
/// how many frames ran after the lift.
Future<int> _checkedFling(
  WidgetTester tester,
  Offset start, {
  required bool Function() deepEnough,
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
  // Past the touch slop. The drag starts here and this first move is not
  // passed on (DragStartBehavior.start): the sheet does not move yet.
  at += const Offset(0, 30);
  t += const Duration(milliseconds: 50);
  await gesture.moveTo(at, timeStamp: t);
  await tester.pump(const Duration(milliseconds: 50));
  check('slop');
  for (var i = 0; i < 80 && !deepEnough(); i++) {
    at += const Offset(0, 8);
    t += const Duration(milliseconds: 50);
    await gesture.moveTo(at, timeStamp: t);
    await tester.pump(const Duration(milliseconds: 50));
    check('down $i');
  }
  expect(deepEnough(), isTrue, reason: 'reached the release depth');
  t += const Duration(milliseconds: 300);
  await tester.pump(const Duration(milliseconds: 300));
  check('hold');
  // The fling in 12 moves: the velocity tracker keeps the last 20 samples,
  // and those must span more than the touch slop for a fling to count, so
  // a short fling cannot be sent in flingFrom's 50.
  const moves = 12;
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
  // Lay out the last moves without moving the clock, then lift.
  await tester.pump();
  check('release');
  await gesture.up(timeStamp: t);
  var frames = 0;
  do {
    await tester.pump(frame);
    frames++;
    check('settle frame $frames');
  } while (tester.binding.hasScheduledFrame && frames < 240);
  return frames;
}

/// A finger held on the screen and moved in steps timestamped 16 ms apart,
/// like real touches, so the release velocity is what the finger did.
class _Held {
  _Held(this.gesture);

  final TestGesture gesture;
  var _t = Duration.zero;

  Future<void> moveBy(double dy) =>
      gesture.moveBy(Offset(0, dy), timeStamp: _t += _tick);

  /// Lifts the finger after it stayed still for [after].
  Future<void> up({Duration after = Duration.zero}) =>
      gesture.up(timeStamp: _t += after);

  static const _tick = Duration(milliseconds: 16);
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
    double height() =>
        tester_.view.physicalSize.height / tester_.view.devicePixelRatio;
    // The sheet opens at its peek detent (half the height) and closes at
    // half of that. Let go slowly nearer the close than the peek and it
    // closes: the midpoint is this far below the peek.
    double midpoint() => height() * 0.125;
    final peekDetent = const GlassSheetDetents().peekFraction;
    final fullDetent = const GlassSheetDetents().fullFraction;
    // How far below the peek the sheet may go before it starts to close.
    double closeDepth() => height() * 0.25;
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

    /// Moves [finger] by [dy] and checks that frame: the sheet follows the
    /// finger exactly, and [expectFrame] holds.
    Future<void> follow(
      _Held finger,
      Type sheet,
      ScrollableState scrollable,
      double offset,
      double dy,
      String at,
    ) async {
      final before = top(sheet);
      await finger.moveBy(dy);
      await tester_.pump();
      expect(
        top(sheet) - before,
        moreOrLessEquals(dy, epsilon: 0.5),
        reason: 'the sheet follows the finger ($at)',
      );
      expectFrame(sheet, scrollable, offset, at);
    }

    /// Steps [finger] by [dy] until [pinned] equals [target], then [extra]
    /// steps more, every step checked by [follow]. Fails if the layout never
    /// switches within [maxSteps].
    Future<void> crossTo(
      _Held finger,
      Type sheet,
      ScrollableState scrollable,
      double offset, {
      required double dy,
      required bool target,
      required String label,
      int extra = 3,
      int maxSteps = 40,
    }) async {
      var crossedAt = -1;
      for (var i = 0; i < maxSteps; i++) {
        await follow(finger, sheet, scrollable, offset, dy, '$label $i');
        if (crossedAt < 0 && pinned() == target) crossedAt = i;
        if (crossedAt >= 0 && i >= crossedAt + extra) return;
      }
      fail('$label: the footer never became ${target ? '' : 'un'}pinned');
    }

    /// Lets [finger] go after a still 300 ms, and checks every frame until
    /// the sheet settles. Returns whether it closed.
    Future<bool> releaseAndSettle(
      _Held finger,
      Type sheet,
      ScrollableState scrollable,
      double offset,
    ) async {
      await tester_.pump(const Duration(milliseconds: 300));
      expectFrame(sheet, scrollable, offset, 'hold');
      await finger.up(after: const Duration(milliseconds: 300));
      var frames = 0;
      var closing = false;
      do {
        await tester_.pump(const Duration(milliseconds: 16));
        frames++;
        expect(tester_.takeException(), isNull, reason: 'frame $frames');
        // Once the route starts to leave, focus leaves with it.
        closing =
            closing ||
            find.byType(sheet).evaluate().isEmpty ||
            !ModalRoute.of(tester_.element(find.byType(sheet)))!.isCurrent;
        if (!closing) {
          expectFrame(sheet, scrollable, offset, 'settle frame $frames');
        }
      } while (tester_.binding.hasScheduledFrame && frames < 240);
      return find.byType(sheet).evaluate().isEmpty;
    }

    for (final v in variants) {
      for (final (name, build, type) in sheets) {
        testWidgets('$name, body drag: one scroll view, the sheet follows the '
            'finger across the switch down, back up and down again with the '
            'finger held, and a slow release below it snaps back to the peek, '
            'or closes past the midpoint (${v.label})', (tester) async {
          tester_ = tester;
          await _open(tester, v, build);
          expect(pinned(), isTrue, reason: 'pinned at first');
          final original = tester.state<ScrollableState>(body(type));
          expect(original.position.pixels, 0, reason: 'the list is at top');
          await focusApply();
          final peek = top(type);
          final finger = _Held(
            await tester.startGesture(tester.getCenter(body(type))),
          );
          // Past the touch slop first: from then on the sheet follows.
          await finger.moveBy(30);
          await tester.pump();
          // Down: the footer moves into the list.
          await crossTo(
            finger,
            type,
            original,
            0,
            dy: 8,
            target: false,
            label: 'down',
          );
          // Back up, finger still down: the footer moves out of the list.
          await crossTo(
            finger,
            type,
            original,
            0,
            dy: -8,
            target: true,
            label: 'up',
            extra: 2,
          );
          // And down again, to where the finger lifts.
          await crossTo(
            finger,
            type,
            original,
            0,
            dy: 8,
            target: false,
            label: 'down again',
          );
          final depth = top(type) - peek;
          expect(depth, lessThan(closeDepth() - 16), reason: 'above the close');
          expect(pinned(), isFalse, reason: 'below the switch at release');
          final closes = depth > midpoint();
          expect(
            (depth - midpoint()).abs(),
            greaterThan(4),
            reason: 'clearly on one side of the midpoint',
          );
          final closed = await releaseAndSettle(finger, type, original, 0);
          expect(closed, closes, reason: 'closes only past the midpoint');
          if (closed) return;
          expect(top(type), moreOrLessEquals(peek, epsilon: 0.5));
          expect(pinned(), isTrue, reason: 'snapped back to the peek');
          _expectApplyUsable(tester, v.size, reason: 'after the snap-back');
        });

        // A fling up from below both the switch and the midpoint: a slow
        // release there would close the sheet, so only the fling's velocity
        // can bring it back open. `opensFully` for the handle (a fling up
        // opens it all the way); the body snaps to the peek or higher.
        Future<void> flingUp(
          WidgetTester tester,
          Finder from,
          double offset, {
          required bool opensFully,
        }) async {
          final scrollable = tester.state<ScrollableState>(body(type));
          final peek = top(type);
          double depth() => top(type) - peek;
          double? switchDepth;
          // The fling goes back up by this much: more than the touch slop,
          // or Flutter does not count it as a fling (isFlingGesture). The
          // release is still past both the switch and the midpoint.
          const back = 24.0;
          var released = false;
          var settled = 0;
          var pinnedAgainAt = -1;
          final frames = await _checkedFling(
            tester,
            tester.getCenter(from),
            deepEnough: () =>
                switchDepth != null &&
                depth() >= math.max(switchDepth!, midpoint()) + back + 8,
            fling: const Offset(0, -back),
            speed: 800,
            check: (at) {
              expectFrame(type, scrollable, offset, at);
              if (switchDepth == null && !pinned()) switchDepth = depth();
              if (at == 'hold') {
                expect(depth(), lessThan(closeDepth() - 8), reason: at);
              }
              if (at == 'release') {
                released = true;
                expect(pinned(), isFalse, reason: 'below the switch ($at)');
                expect(
                  depth(),
                  greaterThan(math.max(switchDepth!, midpoint()) + 4),
                  reason: 'past the midpoint, so a slow release would close',
                );
              }
              if (at.startsWith('settle')) settled++;
              if (released && pinnedAgainAt < 0 && pinned()) {
                pinnedAgainAt = settled;
              }
            },
          );
          expect(frames, greaterThan(1), reason: 'the release animated');
          // Pinned again only after the finger lifted: the release
          // animation itself crosses the switch.
          expect(pinnedAgainAt, greaterThan(0), reason: 'pinned on the way');
          expect(pinned(), isTrue, reason: 'pinned once open');
          expect(
            top(type),
            opensFully
                ? moreOrLessEquals(
                    peek - (fullDetent - peekDetent) * height(),
                    epsilon: 0.5,
                  )
                : lessThanOrEqualTo(peek + 0.5),
            reason: opensFully ? 'at the full detent' : 'at the peek or higher',
          );
          _expectApplyUsable(tester, v.size, reason: 'after the fling');
        }

        testWidgets('$name, timed body fling up from below the switch and the '
            'midpoint: the sheet opens and every frame keeps the layout, the '
            "scroll position and Apply's focus (${v.label})", (tester) async {
          tester_ = tester;
          await _open(tester, v, build, a11y: motion);
          expect(pinned(), isTrue, reason: 'pinned at first');
          expect(
            tester.state<ScrollableState>(body(type)).position.pixels,
            0,
            reason: 'the list is at top',
          );
          await focusApply();
          await flingUp(tester, body(type), 0, opensFully: false);
        });

        testWidgets('$name, handle fling up from below the switch and the '
            'midpoint with the list scrolled: the sheet opens fully and every '
            "frame keeps the layout, the scroll position and Apply's focus "
            '(${v.label})', (tester) async {
          tester_ = tester;
          await _open(tester, v, build, a11y: motion);
          expect(pinned(), isTrue, reason: 'pinned at first');
          final scrollable = tester.state<ScrollableState>(body(type));
          scrollable.position.jumpTo(scrollable.position.maxScrollExtent / 2);
          await tester.pump();
          final offset = scrollable.position.pixels;
          expect(offset, greaterThan(0), reason: 'the list is scrolled');
          await focusApply();
          await flingUp(tester, handle, offset, opensFully: true);
        });

        testWidgets('$name, handle drag with the list scrolled: the scroll '
            'view and its offset are kept across the switch, and a slow '
            'release there snaps back to the peek, or closes when the sheet '
            'is below 0.75 of it (${v.label})', (tester) async {
          tester_ = tester;
          await _open(tester, v, build);
          expect(pinned(), isTrue, reason: 'pinned at first');
          final scrollable = tester.state<ScrollableState>(body(type));
          scrollable.position.jumpTo(scrollable.position.maxScrollExtent / 2);
          await tester.pump();
          final offset = scrollable.position.pixels;
          expect(offset, greaterThan(0), reason: 'the list is scrolled');
          await focusApply();
          final peek = top(type);
          final finger = _Held(
            await tester.startGesture(tester.getCenter(handle)),
          );
          // Past the touch slop: the drag starts, the sheet does not move.
          await finger.moveBy(30);
          await tester.pump();
          await crossTo(
            finger,
            type,
            scrollable,
            offset,
            dy: 8,
            target: false,
            label: 'down',
            extra: 0,
          );
          final depth = top(type) - peek;
          expect(
            (depth - midpoint()).abs(),
            greaterThan(4),
            reason: 'clearly on one side of the close threshold',
          );
          final closed = await releaseAndSettle(
            finger,
            type,
            scrollable,
            offset,
          );
          expect(closed, depth > midpoint(), reason: 'closes only when low');
          if (closed) return;
          expect(top(type), moreOrLessEquals(peek, epsilon: 0.5));
          expect(pinned(), isTrue, reason: 'snapped back to the peek');
        });
      }
    }

    // A phone in landscape: the half-height detent is itself unpinned, and
    // the app opens these sheets at full height, so a held drag crosses the
    // switch starting from either side.
    const phone = HarnessVariant(
      size: Size(640, 360),
      textScale: 1,
      locale: Locale('en'),
      brightness: Brightness.dark,
    );
    for (final (name, build, type) in sheets) {
      for (final atFull in [true, false]) {
        final from = atFull ? 'full height' : 'half height';
        testWidgets('$name, phone landscape, opened at $from: a held body '
            'drag crosses the switch both ways, every step checked, and a '
            'slow release snaps back (${phone.label})', (tester) async {
          tester_ = tester;
          await _open(
            tester,
            phone,
            build,
            detents: atFull
                ? GlassSheetDetents.full
                : const GlassSheetDetents(),
          );
          expect(pinned(), atFull, reason: 'the layout at $from');
          final original = tester.state<ScrollableState>(body(type));
          expect(original.position.pixels, 0, reason: 'the list is at top');
          await focusApply();
          final rest = top(type);
          final finger = _Held(
            await tester.startGesture(tester.getCenter(body(type))),
          );
          // Away from the detent first: down from full, up from half.
          final away = atFull ? 8.0 : -8.0;
          await finger.moveBy(away.sign * 30);
          await tester.pump();
          await crossTo(
            finger,
            type,
            original,
            0,
            dy: away,
            target: !atFull,
            label: 'away',
            extra: 2,
          );
          // And back, finger still down.
          await crossTo(
            finger,
            type,
            original,
            0,
            dy: -away,
            target: atFull,
            label: 'back',
            extra: 0,
          );
          // On to the detent, so letting go snaps back to it.
          for (var i = 0; (top(type) - rest).abs() > 8; i++) {
            expect(i, lessThan(40), reason: 'back near the detent');
            await follow(finger, type, original, 0, -away, 'to rest $i');
          }
          expect(pinned(), atFull, reason: 'the layout at $from again');
          final closed = await releaseAndSettle(finger, type, original, 0);
          expect(closed, isFalse, reason: 'near its detent: it stays open');
          expect(top(type), moreOrLessEquals(rest, epsilon: 0.5));
          expect(pinned(), atFull, reason: 'back at $from');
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
