// SPDX-License-Identifier: GPL-3.0-or-later

// F23: an unselected chip is told apart from the surface by its outline
// alone, so the outline needs 3:1 (WCAG 1.4.11) against every surface a chip
// sits on, the glass sheet included. F21: a selected chip's label is text and
// needs 4.5:1 against the chip's fill.

import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _palettes = {
  'dark': ConsolarrColorRoles.dark,
  'light': ConsolarrColorRoles.light,
  'dark high contrast': ConsolarrColorRoles.darkHighContrast,
  'light high contrast': ConsolarrColorRoles.lightHighContrast,
};

/// WCAG 1.4.11 minimum for user interface components.
const _nonText = 3.0;

ThemeData _theme(ConsolarrColorRoles r) =>
    switch ((r.brightness, r.isHighContrast)) {
      (Brightness.dark, final hc) => ConsolarrTheme.dark(highContrast: hc),
      (Brightness.light, final hc) => ConsolarrTheme.light(highContrast: hc),
    };

void main() {
  for (final MapEntry(key: name, value: r) in _palettes.entries) {
    group(name, () {
      test('the border role is 3:1 on every surface', () {
        for (final surface in r.surfaces) {
          expect(
            contrastRatio(r.border, surface),
            greaterThanOrEqualTo(_nonText),
            reason: 'border on $surface',
          );
        }
      });

      test('the border role is 3:1 on the glass sheet over black and '
          'white', () {
        for (final backdrop in const [Color(0xFF000000), Color(0xFFFFFFFF)]) {
          final sheet = Color.alphaBlend(glassSheetTint(r), backdrop);
          expect(
            contrastRatio(r.border, sheet),
            greaterThanOrEqualTo(_nonText),
            reason: 'border on the sheet over $backdrop',
          );
        }
      });

      test('an unselected chip is outlined in the border role', () {
        final side = _theme(r).chipTheme.side!;
        final unselected = WidgetStateProperty.resolveAs<BorderSide?>(
          side,
          const {},
        );
        expect(unselected?.color, r.border);
        expect(unselected?.width, greaterThanOrEqualTo(1));
      });

      test('a selected chip is filled, not outlined', () {
        final selected = WidgetStateProperty.resolveAs<BorderSide?>(
          _theme(r).chipTheme.side!,
          const {WidgetState.selected},
        );
        expect(
          selected == null ||
              selected.style == BorderStyle.none ||
              selected.width == 0 ||
              selected.color.a == 0,
          isTrue,
        );
      });

      test('a selected chip label is 4.5:1 on its fill', () {
        final scheme = _theme(r).colorScheme;
        expect(
          contrastRatio(scheme.onSecondaryContainer, scheme.secondaryContainer),
          greaterThanOrEqualTo(wcagAaNormalText),
        );
      });
    });
  }

  testWidgets('chips in the app take the outline from the theme', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ConsolarrTheme.dark(),
        home: Material(
          child: FilterChip(label: const Text('Example'), onSelected: (_) {}),
        ),
      ),
    );
    final material = tester.widget<Material>(
      find
          .descendant(
            of: find.byType(FilterChip),
            matching: find.byType(Material),
          )
          .first,
    );
    final shape = material.shape! as OutlinedBorder;
    expect(shape.side.color, ConsolarrColorRoles.dark.border);
  });
}
