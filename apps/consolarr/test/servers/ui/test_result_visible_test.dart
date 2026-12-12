// SPDX-License-Identifier: GPL-3.0-or-later

// F17: the "Test connection" result must not open under the gesture bar.
// The button is often the last thing on screen when it is tapped, and the
// result appears below it: the server editor and the onboarding details step
// (the same panel) bring the whole result into view, clear of the system
// gesture zone (which can be taller than the safe-area padding).

import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/shared/errors/connection_error_message.dart';
import 'package:consolarr/features/servers/presentation/onboarding_screen.dart';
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
  HarnessVariant(
    size: Size(320, 568),
    textScale: 2,
    locale: Locale('ar'),
    brightness: Brightness.dark,
  ),
];

/// The two screens that show the connection test.
enum _Screen { editor, onboarding }

Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);

Future<AppLocalizations> _open(
  WidgetTester tester,
  UiHarness h,
  HarnessVariant v,
  _Screen screen, {
  bool reduceMotion = true,
}) async {
  tester.view
    ..viewPadding = const FakeViewPadding(bottom: 24)
    ..padding = const FakeViewPadding(bottom: 24)
    ..systemGestureInsets = const FakeViewPadding(bottom: _gestureZone);
  addTearDown(tester.view.resetViewPadding);
  addTearDown(tester.view.resetPadding);
  addTearDown(tester.view.resetSystemGestureInsets);
  applyVariantView(tester, v);
  final l10n = await AppLocalizations.delegate.load(v.locale);
  await tester.pumpWidget(
    h.app(v, switch (screen) {
      _Screen.editor => const ServerEditorScreen(),
      _Screen.onboarding => const OnboardingScreen(),
    }, reduceMotion: reduceMotion),
  );
  await _settle(tester, reduceMotion);
  if (screen == _Screen.onboarding) {
    for (final step in [find.text(l10n.onboardingStart), find.text('Sonarr')]) {
      await tester.ensureVisible(step);
      await _settle(tester, reduceMotion);
      await tester.tap(step);
      await _settle(tester, reduceMotion);
    }
  }
  await tester.enterText(_field(l10n.serverFieldName), 'Example Sonarr');
  await tester.enterText(
    _field(l10n.serverFieldAddress),
    'https://sonarr.example',
  );
  await tester.enterText(_field(l10n.serverFieldApiKey), 'test-key-0000');
  await _settle(tester, reduceMotion);
  if (screen == _Screen.onboarding) {
    // The test is on the step after the details.
    final next = find.text(l10n.onboardingNext);
    await tester.ensureVisible(next);
    await _settle(tester, reduceMotion);
    await tester.tap(next);
    await _settle(tester, reduceMotion);
  }
  return l10n;
}

/// With motion the scroll animates: pumped for a fixed time, not settled.
Future<void> _settle(WidgetTester tester, bool reduceMotion) async {
  if (reduceMotion) {
    await tester.pumpAndSettle();
  } else {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }
}

/// Scrolls only as far as the button (so it sits at the bottom edge, as when
/// a user scrolls to it), taps it and lets the result settle.
Future<void> _testConnection(
  WidgetTester tester,
  AppLocalizations l10n, {
  bool reduceMotion = true,
}) async {
  final button = find.text(l10n.serverTestButton);
  await tester.ensureVisible(button);
  await _settle(tester, reduceMotion);
  await tester.tap(button);
  await _settle(tester, reduceMotion);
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

/// The accessibility checks with the result shown: the result's contrast at
/// every scroll position it is fully visible in, then the screen from the
/// top (at the revealed position a control above can be cut by the top
/// edge, which the tap-target check would count as a small target).
Future<void> _expectAccessibleResult(WidgetTester tester) async {
  await expectTextContrastWhileScrolling(tester);
  await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
  await tester.pumpAndSettle();
  await expectAccessible(tester);
}

void main() {
  for (final screen in _Screen.values) {
    for (final v in _variants) {
      testWidgets('${screen.name} success: the whole result is in view, '
          'above the gesture bar (${v.label})', (tester) async {
        final h = UiHarness();
        final l10n = await _open(tester, h, v, screen);
        await _testConnection(tester, l10n);
        expect(find.text(l10n.serverTestSuccessLabel), findsOneWidget);
        _expectClearOfGestureZone(tester, find.textContaining('4.0.1'), v);
        await _expectAccessibleResult(tester);
      });

      testWidgets('${screen.name} failure: message and fix hint are in view, '
          'above the gesture bar (${v.label})', (tester) async {
        final h = UiHarness(
          tester: FakeTester([
            const ConnectionTestFailure(AppError(ErrorCategory.timeout)),
          ]),
        );
        final l10n = await _open(tester, h, v, screen);
        await _testConnection(tester, l10n);
        expect(find.text(l10n.serverTestFailedLabel), findsOneWidget);
        expect(find.text(l10n.connErrorTimeoutMessage), findsOneWidget);
        // The fix hint is the last line of the result.
        final hint = connectionErrorMessage(
          l10n,
          const AppError(ErrorCategory.timeout),
          kind: ServiceKind.sonarr,
        ).hint;
        _expectClearOfGestureZone(tester, find.text(hint), v);
        await _expectAccessibleResult(tester);
      });
    }

    testWidgets('${screen.name}: with motion on, the result scrolls into view '
        'too (animated)', (tester) async {
      final v = _variants.first;
      final h = UiHarness();
      final l10n = await _open(tester, h, v, screen, reduceMotion: false);
      await _testConnection(tester, l10n, reduceMotion: false);
      expect(find.text(l10n.serverTestSuccessLabel), findsOneWidget);
      _expectClearOfGestureZone(tester, find.textContaining('4.0.1'), v);
    });
  }
}
