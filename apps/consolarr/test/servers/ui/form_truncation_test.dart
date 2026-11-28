// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/presentation/onboarding_screen.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support.dart';

const _v = HarnessVariant(
  size: Size(320, 568),
  textScale: 2,
  locale: Locale('ar'),
  brightness: Brightness.light,
);

/// Text of every paragraph that was cut by `maxLines` or an ellipsis.
List<String> _truncated(WidgetTester tester) {
  final out = <String>[];
  void visit(RenderObject o) {
    if (o is RenderParagraph && o.didExceedMaxLines) {
      out.add(o.text.toPlainText());
    }
    o.visitChildren(visit);
  }

  visit(tester.binding.rootElement!.renderObject!);
  return out;
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('ar x2.0 x320: no form label or error text is cut off', (
    tester,
  ) async {
    applyVariantView(tester, _v);
    await tester.pumpWidget(UiHarness().app(_v, const OnboardingScreen()));
    await tester.pumpAndSettle();
    await _tap(tester, find.byType(FilledButton).first);
    await _tap(tester, find.byType(ListTile).first);
    await _tap(tester, find.byType(FilledButton).last);

    final seen = <String>{};
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first);
    scroll.position.jumpTo(0);
    await tester.pumpAndSettle();
    while (true) {
      seen.addAll(_truncated(tester));
      if (scroll.position.pixels >= scroll.position.maxScrollExtent) break;
      scroll.position.jumpTo(
        (scroll.position.pixels + 200).clamp(
          0,
          scroll.position.maxScrollExtent,
        ),
      );
      await tester.pumpAndSettle();
    }
    // The address hint is only an example (a URL that cannot wrap).
    final l10n = await AppLocalizations.delegate.load(const Locale('ar'));
    expect(seen.difference({l10n.serverFieldAddressHint}), isEmpty);
  });
}
