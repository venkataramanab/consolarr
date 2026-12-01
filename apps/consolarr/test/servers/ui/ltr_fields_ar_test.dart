// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/servers/presentation/server_editor_screen.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support.dart';

const _ar = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('ar'),
  brightness: Brightness.dark,
);

void main() {
  testWidgets('ar: address and path prefix edit left to right, the data is '
      'unchanged, the name field follows the locale', (tester) async {
    applyVariantView(tester, _ar);
    await tester.pumpWidget(UiHarness().app(_ar, const ServerEditorScreen()));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    // Name, address, path prefix, then the credential fields.
    final name = fields.at(0);
    final address = fields.at(1);
    final prefix = fields.at(2);

    await tester.enterText(address, 'https://sonarr.example:8989');
    await tester.enterText(prefix, '/sonarr');
    await tester.pumpAndSettle();

    TextDirection? editing(Finder f) => tester
        .widget<EditableText>(
          find.descendant(of: f, matching: find.byType(EditableText)),
        )
        .textDirection;
    expect(editing(address), TextDirection.ltr);
    expect(editing(prefix), TextDirection.ltr);
    // Unset: it follows the locale (right to left in ar).
    expect(editing(name), isNull);
    // Only the field's direction changed: the text is exactly what was typed.
    expect(
      tester.widget<TextField>(address).controller!.text,
      'https://sonarr.example:8989',
    );
    expect(tester.widget<TextField>(prefix).controller!.text, '/sonarr');
    expectNoFrameworkExceptions(tester);
  });
}
