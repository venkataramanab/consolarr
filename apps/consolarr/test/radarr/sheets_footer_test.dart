// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/radarr/application/radarr_providers.dart';
import 'package:consolarr/features/radarr/domain/library_query.dart';
import 'package:consolarr/features/radarr/presentation/radarr_sections.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'harness.dart';
import 'support.dart';

const _gestureZone = 32.0;

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(RadarrLibraryScreen)));

Future<void> _openLibrary(WidgetTester tester, HarnessVariant v) async {
  tester.view
    ..viewPadding = const FakeViewPadding(bottom: 24)
    ..padding = const FakeViewPadding(bottom: 24)
    ..systemGestureInsets = const FakeViewPadding(bottom: _gestureZone);
  addTearDown(tester.view.resetViewPadding);
  addTearDown(tester.view.resetPadding);
  addTearDown(tester.view.resetSystemGestureInsets);
  final api = FakeRadarrApi(
    moviesResult: Result.ok([
      for (var i = 0; i < 5; i++) fakeMovie(i + 1, title: 'Example Movie $i'),
    ]),
  );
  applyVariantView(tester, v);
  await tester.pumpWidget(radarrApp(v, api, const RadarrLibraryScreen()));
  await tester.pumpAndSettle();
}

Finder get _apply => find.widgetWithText(FilledButton, 'Apply');

void _expectApplyUsable(WidgetTester tester, HarnessVariant v) {
  expect(_apply, findsOneWidget, reason: v.label);
  expect(
    tester.getRect(_apply).bottom,
    lessThanOrEqualTo(v.size.height - _gestureZone),
    reason: 'Apply above the gesture zone in $v',
  );
  expect(_apply.hitTestable(), findsOneWidget, reason: v.label);
}

void main() {
  const phoneVariant = HarnessVariant(
    size: Size(360, 800),
    textScale: 1,
    locale: Locale('en'),
    brightness: Brightness.dark,
  );

  for (final opener in ['Sort:', 'Filter']) {
    testWidgets('Radarr "$opener" sheet: Apply is visible without scrolling at '
        '360x800 x1.0', (tester) async {
      await _openLibrary(tester, phoneVariant);
      await tester.tap(find.textContaining(opener).first);
      await tester.pumpAndSettle();
      _expectApplyUsable(tester, phoneVariant);
    });
  }

  testWidgets('Radarr sort: closing with edits asks, Discard keeps the old '
      'sort, Keep editing keeps the draft', (tester) async {
    await _openLibrary(tester, phoneVariant);
    final before = _container(tester).read(libraryQueryProvider);
    await tester.tap(find.textContaining('Sort:').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Title').last);
    await tester.pump();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.byType(GlassSheet), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(GlassSheet), findsNothing);
    expect(_container(tester).read(libraryQueryProvider).sort, before.sort);
  });

  testWidgets('Radarr filter: applying closes with no prompt and keeps the '
      'choice', (tester) async {
    await _openLibrary(tester, phoneVariant);
    await tester.tap(find.textContaining('Filter').first);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(FilterSheet),
        matching: find.text('Missing'),
      ),
    );
    await tester.pump();
    await tester.tap(_apply);
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsNothing);
    expect(find.byType(GlassSheet), findsNothing);
    expect(
      _container(tester).read(libraryQueryProvider).filter.file,
      FileFilter.missing,
    );
  });

  testWidgets('both sheets: Apply stays usable across sizes, scales and '
      'themes, accessible', (tester) async {
    for (final opener in ['Sort:', 'Filter']) {
      // The locale stress cases (ar, en_XA) run in the design system's sheet
      // tests; the toolbar here is opened by its English text.
      for (final v in harnessMatrix(locales: const [Locale('en')])) {
        await _openLibrary(tester, v);
        await tester.tap(find.textContaining(opener).first);
        await tester.pumpAndSettle();
        expectNoFrameworkExceptions(tester, context: v.label);
        _expectApplyUsable(tester, v);
        await expectAccessible(tester);
      }
    }
  });
}
