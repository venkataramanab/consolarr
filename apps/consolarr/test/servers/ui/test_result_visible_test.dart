// SPDX-License-Identifier: GPL-3.0-or-later

// F17: the "Test connection" result must not open under the gesture bar.
// The button is often the last thing on screen when it is tapped, and the
// result appears below it: the editor brings the whole result into view,
// clear of the system gesture zone (which can be taller than the safe-area
// padding).

import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/shared/errors/connection_error_message.dart';
import 'package:consolarr/features/servers/presentation/server_editor_screen.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support.dart';

const _gestureZone = 32.0;

const _variants = [
  HarnessVariant(
    size: Size(360, 640),
    textScale: 1,
    locale: Locale('en'),
    brightness: Brightness.dark,
  ),
  HarnessVariant(
    size: Size(320, 568),
    textScale: 2,
    locale: Locale('en'),
    brightness: Brightness.light,
  ),
];

Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);

Future<void> _openFilledEditor(
  WidgetTester tester,
  UiHarness h,
  HarnessVariant v,
) async {
  tester.view
    ..viewPadding = const FakeViewPadding(bottom: 24)
    ..padding = const FakeViewPadding(bottom: 24)
    ..systemGestureInsets = const FakeViewPadding(bottom: _gestureZone);
  addTearDown(tester.view.resetViewPadding);
  addTearDown(tester.view.resetPadding);
  addTearDown(tester.view.resetSystemGestureInsets);
  applyVariantView(tester, v);
  await tester.pumpWidget(h.app(v, const ServerEditorScreen()));
  await tester.pumpAndSettle();
  await tester.enterText(_field('Display name'), 'Example Sonarr');
  await tester.enterText(_field('Address'), 'https://sonarr.example');
  await tester.enterText(_field('API key'), 'test-key-0000');
  await tester.pumpAndSettle();
}

/// Scrolls only as far as the button (so it sits at the bottom edge, as when
/// a user scrolls to it), taps it and lets the result settle.
Future<void> _testConnection(WidgetTester tester) async {
  final button = find.text('Test connection');
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void _expectClearOfGestureZone(
  WidgetTester tester,
  Finder last,
  HarnessVariant v,
) {
  expect(last, findsOneWidget, reason: v.label);
  expect(
    tester.getRect(last).bottom,
    lessThanOrEqualTo(v.size.height - _gestureZone),
    reason: 'the result ends above the gesture zone in ${v.label}',
  );
  expect(last.hitTestable(), findsOneWidget, reason: v.label);
}

/// The accessibility checks on the editor with the result shown, from the
/// top of the form: at the revealed position a control above can be cut by
/// the top edge, which the tap-target check would count as a small target.
Future<void> _expectAccessibleFromTop(WidgetTester tester) async {
  await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
  await tester.pumpAndSettle();
  await expectAccessible(tester);
}

void main() {
  for (final v in _variants) {
    testWidgets('success: the whole result is in view, above the gesture '
        'bar (${v.label})', (tester) async {
      final h = UiHarness();
      await _openFilledEditor(tester, h, v);
      await _testConnection(tester);
      expect(find.text('Connected'), findsOneWidget);
      _expectClearOfGestureZone(tester, find.textContaining('4.0.1'), v);
      await _expectAccessibleFromTop(tester);
    });

    testWidgets('failure: message and fix hint are in view, above the '
        'gesture bar (${v.label})', (tester) async {
      final h = UiHarness(
        tester: FakeTester([
          const ConnectionTestFailure(AppError(ErrorCategory.timeout)),
        ]),
      );
      await _openFilledEditor(tester, h, v);
      await _testConnection(tester);
      expect(find.text('Failed'), findsOneWidget);
      expect(find.text('The server did not answer in time.'), findsOneWidget);
      // The fix hint is the last line of the result.
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      final hint = connectionErrorMessage(
        l10n,
        const AppError(ErrorCategory.timeout),
        kind: ServiceKind.sonarr,
      ).hint;
      _expectClearOfGestureZone(tester, find.text(hint), v);
      await _expectAccessibleFromTop(tester);
    });
  }
}
