// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support/host.dart';

const _phone = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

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
}) => SortSheet<int>(
  title: 'Sort',
  options: _sortOptions,
  selected: 0,
  ascending: true,
  ascendingLabel: 'Ascending',
  descendingLabel: 'Descending',
  saveAsDefaultLabel: 'Save as default',
  applyLabel: 'Apply',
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
            detents: GlassSheetDetents.full,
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

Finder get _apply => find.widgetWithText(FilledButton, 'Apply');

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

void main() {
  group('sticky footer', () {
    testWidgets('sort: Apply is visible without scrolling at 360x800 x1.0 and '
        'stays above the gesture zone', (tester) async {
      var applied = 0;
      await _open(
        tester,
        _phone,
        (c) => _sort(controller: c, onApply: (_, _, _) => applied++),
      );
      _expectApplyUsable(tester, _phone.size);
      // The direction toggle is above the footer, never under the gesture
      // handle or the system bar.
      final toggle = find.byType(SegmentedButton<bool>);
      if (toggle.evaluate().isNotEmpty &&
          toggle.hitTestable().evaluate().isNotEmpty) {
        expect(
          tester.getRect(toggle).bottom,
          lessThanOrEqualTo(tester.getRect(_apply).top),
        );
        expect(
          tester.getRect(toggle).bottom,
          lessThanOrEqualTo(_phone.size.height - _gestureZone),
        );
      }
      await tester.tap(_apply);
      expect(applied, 1);
    });

    testWidgets('filter: Apply is visible without scrolling at 360x800', (
      tester,
    ) async {
      await _open(tester, _phone, (c) => _filter(controller: c));
      _expectApplyUsable(tester, _phone.size);
    });

    testWidgets('the content scrolls under the footer, the footer stays', (
      tester,
    ) async {
      await _open(tester, _phone, (c) => _sort(controller: c));
      final before = tester.getRect(_apply);
      await tester.drag(find.text('Sort key 3'), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.getRect(_apply), before);
      // The last control (save as default) can be scrolled into view above it.
      final save = find.text('Save as default');
      expect(save, findsOneWidget);
      expect(tester.getRect(save).bottom, lessThanOrEqualTo(before.top));
    });

    testWidgets('full matrix: Apply stays usable, no overflow, accessible', (
      tester,
    ) async {
      for (final sheet in <Widget Function(ScrollController)>[
        (c) => _sort(controller: c),
        (c) => _filter(controller: c),
      ]) {
        for (final v in harnessMatrix()) {
          await _open(tester, v, sheet);
          expectNoFrameworkExceptions(tester, context: v.label);
          _expectApplyUsable(tester, v.size, reason: v.label);
          await expectAccessible(tester);
          Navigator.of(tester.element(find.byType(GlassSheet))).pop();
          await tester.pumpAndSettle();
        }
      }
    });
  });

  group('goldens', () {
    for (final (name, builder) in <(String, Widget Function(ScrollController))>[
      ('sort', (c) => _sort(controller: c)),
      ('filter', (c) => _filter(controller: c)),
    ]) {
      testWidgets('$name sheet with sticky footer (en, dark, 360x800)', (
        tester,
      ) async {
        await _open(tester, _phone, builder);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/${name}_sheet_footer_dark_en_360x800.png'),
        );
      });
    }
  });

  group('dismissing with unapplied changes', () {
    Future<void> change(WidgetTester tester) async {
      await tester.tap(find.text('Sort key 2'));
      await tester.pump();
    }

    testWidgets('close button asks; Keep editing keeps the sheet and the '
        'choice', (tester) async {
      var applied = 0;
      await _open(
        tester,
        _phone,
        (c) => _sort(controller: c, onApply: (_, _, _) => applied++),
      );
      await change(tester);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.byType(SortSheet<int>), findsOneWidget);
      // The draft is intact: applying reports the changed choice.
      await tester.tap(_apply);
      expect(applied, 1);
    });

    testWidgets('Discard closes without applying', (tester) async {
      var applied = 0;
      await _open(
        tester,
        _phone,
        (c) => _sort(controller: c, onApply: (_, _, _) => applied++),
      );
      await change(tester);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.byType(SortSheet<int>), findsNothing);
      expect(applied, 0);
    });

    testWidgets('system Back asks too', (tester) async {
      await _open(tester, _phone, (c) => _sort(controller: c));
      await change(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      expect(find.byType(SortSheet<int>), findsOneWidget);
    });

    testWidgets('tapping the scrim asks too', (tester) async {
      await _open(tester, _phone, (c) => _sort(controller: c));
      await change(tester);
      await tester.tapAt(const Offset(180, 20));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
    });

    testWidgets('dragging the sheet down asks, and Keep editing restores it', (
      tester,
    ) async {
      await _open(tester, _phone, (c) => _sort(controller: c));
      await change(tester);
      await tester.fling(
        find.byKey(const ValueKey('glass-sheet-handle')),
        const Offset(0, 700),
        2000,
      );
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.byType(SortSheet<int>), findsOneWidget);
      _expectApplyUsable(tester, _phone.size);
    });

    testWidgets('dragging the content down asks too', (tester) async {
      await _open(tester, _phone, (c) => _sort(controller: c));
      await change(tester);
      // Scroll to the top first, then pull the whole sheet down.
      await tester.fling(find.text('Sort key 4'), const Offset(0, 900), 3000);
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.byType(SortSheet<int>), findsOneWidget);
      _expectApplyUsable(tester, _phone.size);
    });

    testWidgets('dragging a clean sheet down still closes it', (tester) async {
      await _open(tester, _phone, (c) => _sort(controller: c));
      await tester.fling(
        find.byKey(const ValueKey('glass-sheet-handle')),
        const Offset(0, 700),
        2000,
      );
      await tester.pumpAndSettle();
      expect(find.byType(SortSheet<int>), findsNothing);
    });

    testWidgets('no changes: every route closes at once, no prompt', (
      tester,
    ) async {
      await _open(tester, _phone, (c) => _sort(controller: c));
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(SortSheet<int>), findsNothing);
    });

    testWidgets('reverting the choice is not a change', (tester) async {
      await _open(tester, _phone, (c) => _sort(controller: c));
      await change(tester);
      await tester.tap(find.text('Sort key 0'));
      await tester.pump();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(SortSheet<int>), findsNothing);
    });

    testWidgets('filter: a toggled chip is a change; Apply closes without a '
        'prompt', (tester) async {
      FilterSelection? applied;
      await _open(
        tester,
        _phone,
        (c) => _filter(controller: c, onApply: (s, _) => applied = s),
      );
      await tester.tap(find.text('Chip 1'));
      await tester.pump();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      await tester.tap(_apply);
      expect(applied!.of('a'), {'1'});
    });

    testWidgets('the dialog is accessible in every locale at 2.0', (
      tester,
    ) async {
      for (final v in harnessMatrix(
        sizes: const [Size(320, 568)],
        textScales: const [2],
      )) {
        await _open(tester, v, (c) => _sort(controller: c));
        await tester.tap(find.text('Sort key 2'));
        await tester.pump();
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.text('Discard changes?'), findsOneWidget, reason: '$v');
        expectNoFrameworkExceptions(tester, context: v.label);
        await expectAccessible(tester);
        await tester.tap(find.text('Discard'));
        await tester.pumpAndSettle();
      }
    });
  });
}
