// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support/host.dart';

// F20: a destructive confirmation shows its action in the error colour and
// starts with focus on Cancel, so Enter never destroys by accident.

const _v = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

/// Pumps a host with an "open" button; returns the dialog's result future.
Future<Future<bool>> _open(
  WidgetTester tester, {
  HarnessVariant v = _v,
  A11yVariant a11y = A11yVariant.normal,
  String title = 'Delete Example Server?',
  String message = 'Its saved key goes too.',
}) async {
  applyVariantView(tester, v);
  late Future<bool> result;
  await tester.pumpWidget(
    hostApp(
      v,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => result = showConfirmDialog(
            context,
            title: title,
            message: message,
            cancelLabel: 'Cancel',
            confirmLabel: 'Delete',
          ),
          child: const Text('open'),
        ),
      ),
      a11y: a11y,
      scroll: false,
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return result;
}

Finder _button(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(TextButton));

void main() {
  testWidgets('Cancel has focus when the dialog opens', (tester) async {
    await _open(tester);
    final cancel = tester.widget<TextButton>(_button('Cancel'));
    expect(cancel.autofocus, isTrue);
    expect(
      Focus.of(tester.element(find.text('Cancel'))).hasFocus,
      isTrue,
      reason: 'focus starts on Cancel',
    );
  });

  testWidgets('Enter on open cancels', (tester) async {
    final result = await _open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(await result, isFalse);
    expect(find.text('Delete'), findsNothing);
  });

  testWidgets('confirm resolves true, Cancel and the barrier false', (
    tester,
  ) async {
    var result = await _open(tester);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(await result, isTrue);

    result = await _open(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isFalse);

    result = await _open(tester);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(await result, isFalse);
  });

  testWidgets('Back closes the dialog and resolves false', (tester) async {
    final result = await _open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(await result, isFalse);
    expect(find.byType(ConfirmDialog), findsNothing);
  });

  for (final brightness in Brightness.values) {
    for (final a11y in [A11yVariant.normal, A11yVariant.highContrastVariant]) {
      testWidgets('the action is in the error colour at 4.5:1 '
          '(${brightness.name}, ${a11y.name})', (tester) async {
        final v = HarnessVariant(
          size: _v.size,
          textScale: 1,
          locale: _v.locale,
          brightness: brightness,
        );
        await _open(tester, v: v, a11y: a11y);
        final context = tester.element(find.text('Delete'));
        final roles = context.roles;
        final style = DefaultTextStyle.of(context).style;
        expect(style.color, roles.error);
        final surface = tester
            .widget<Material>(
              find
                  .descendant(
                    of: find.byType(AlertDialog),
                    matching: find.byType(Material),
                  )
                  .first,
            )
            .color!;
        expect(contrastRatio(roles.error, surface), greaterThanOrEqualTo(4.5));
        // Cancel keeps the normal action colour.
        final cancelStyle = DefaultTextStyle.of(
          tester.element(find.text('Cancel')),
        ).style;
        expect(cancelStyle.color, isNot(roles.error));
        // Pressing tints in the error colour too.
        final overlay = tester
            .widget<TextButton>(_button('Delete'))
            .style!
            .overlayColor!
            .resolve({WidgetState.pressed})!;
        expect(overlay.withValues(alpha: 1), roles.error.withValues(alpha: 1));
      });
    }
  }

  testWidgets('a long title and a long warning scroll at 320x568 and text '
      'scale 2: the title shows first, the warning scrolls to its end, and '
      'both actions stay on screen', (tester) async {
    const v = HarnessVariant(
      size: Size(320, 568),
      textScale: 2,
      locale: Locale('en'),
      brightness: Brightness.dark,
    );
    const title =
        'Delete Example Server with a very long name, and '
        'everything that was saved for it?';
    final warning = [
      for (var i = 1; i <= 12; i++) 'Warning line $i of the long message.',
    ].join(' ');
    await _open(tester, v: v, title: title, message: warning);
    expect(tester.takeException(), isNull, reason: 'no overflow on open');
    final titleText = find.text(title);
    final scrollable = find.ancestor(
      of: find.text(warning),
      matching: find.byType(Scrollable),
    );
    expect(scrollable, findsWidgets, reason: 'the content scrolls');
    final viewport = tester.getRect(scrollable.first);
    // Before scrolling: the title's start is in view.
    expect(
      tester.getRect(titleText).top,
      greaterThanOrEqualTo(viewport.top - 0.5),
      reason: 'the title starts in view',
    );
    expect(
      tester.getRect(titleText).top,
      lessThan(viewport.bottom),
      reason: 'the title is in view before scrolling',
    );
    for (final label in ['Cancel', 'Delete']) {
      expect(_button(label).hitTestable(), findsOneWidget, reason: label);
    }
    await expectAccessible(tester);

    await tester.drag(scrollable.first, const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'no overflow scrolled');
    expect(
      tester.getRect(find.text(warning)).bottom,
      lessThanOrEqualTo(viewport.bottom + 0.5),
      reason: 'the end of the warning shows',
    );
    for (final label in ['Cancel', 'Delete']) {
      expect(_button(label).hitTestable(), findsOneWidget, reason: label);
    }
    await expectAccessible(tester);
  });

  testWidgets('accessible across the stress variants', (tester) async {
    for (final v in harnessMatrix(
      sizes: const [Size(320, 568)],
      brightnesses: const [Brightness.dark, Brightness.light],
    )) {
      await _open(tester, v: v);
      await expectAccessible(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }
  });
}
