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
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Finder get _apply => find.byType(FilledButton);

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

  for (final v in const [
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
  ]) {
    testWidgets('dragging the sheet past the pinned-footer height keeps one '
        'scroll view, and the sheet follows the finger (${v.label})', (
      tester,
    ) async {
      await _open(tester, v, (c) => _sort(controller: c));
      final body = find
          .descendant(
            of: find.byType(SortSheet<int>),
            matching: find.byType(Scrollable),
          )
          .first;
      final original = tester.state<ScrollableState>(body);
      bool pinned() => find
          .ancestor(of: _apply, matching: find.byType(SingleChildScrollView))
          .evaluate()
          .isEmpty;
      // Opens tall enough to pin the footer; the drag then unpins it.
      expect(pinned(), isTrue, reason: 'pinned at first');
      final layouts = {pinned()};
      final sheetTop = tester.getTopLeft(find.byType(SortSheet<int>)).dy;
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Sort key 0')),
      );
      var moved = 0.0;
      // Small steps, stopping once the footer has moved: further down the
      // sheet would close.
      for (var i = 0; i < 30 && layouts.length < 2; i++) {
        await gesture.moveBy(const Offset(0, 10));
        moved += 10;
        await tester.pump();
        expect(
          identical(tester.state<ScrollableState>(body), original),
          isTrue,
          reason: 'the scroll view is kept at ${moved.round()} dp',
        );
        layouts.add(pinned());
      }
      final top = tester.getTopLeft(find.byType(SortSheet<int>)).dy;
      expect(
        top - sheetTop,
        greaterThan(moved / 2),
        reason: 'the sheet moved down with the finger',
      );
      expect(layouts, {true, false}, reason: 'the drag crossed the threshold');
      await gesture.up();
      await tester.pumpAndSettle();
    });
  }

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
