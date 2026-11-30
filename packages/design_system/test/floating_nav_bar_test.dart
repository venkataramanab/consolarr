// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:ui' show Tristate;

import 'package:design_system/design_system.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

/// The six destinations of the real app, the widest case.
const _labels = [
  'Dashboard',
  'Series',
  'Movies',
  'Torrents',
  'Settings',
  'Servers',
];

const _arLabels = [
  'الرئيسية',
  'المسلسلات',
  'الأفلام',
  'التورنت',
  'الإعدادات',
  'الخوادم',
];

const _xaLabels = [
  '[Ðàšĥƀöàŕð~~~~]',
  '[Šéŕîéš~~]',
  '[Mövîéš~~]',
  '[Ţöŕŕéñţš~~~]',
  '[Šéţţîñğš~~~]',
  '[Šéŕvéŕš~~]',
];

Widget _bar(HarnessVariant v, {List<String> labels = _labels, int sel = 0}) =>
    harnessApp(
      v,
      ConsolarrEffectsScope(
        reduceMotion: true,
        child: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: FloatingNavBar(
              selectedIndex: sel,
              onSelected: (_) {},
              destinations: [
                for (final l in labels)
                  FloatingNavDestination(
                    icon: Icons.circle_outlined,
                    selectedIcon: Icons.circle,
                    label: l,
                  ),
              ],
            ),
          ),
        ),
      ),
    );

/// The on-screen font size of a label: its style size times the scale the
/// bar's FittedBox applied to fit the text into its slot.
double _paintedFontSize(WidgetTester tester, String label) {
  final text = tester.widget<Text>(find.text(label));
  final fitted = find.ancestor(
    of: find.text(label),
    matching: find.byType(FittedBox),
  );
  var scale = 1.0;
  if (fitted.evaluate().isNotEmpty) {
    final slot = tester.getSize(fitted.first);
    final natural = tester.getSize(find.text(label));
    if (natural.width > slot.width) scale = slot.width / natural.width;
  }
  return (text.style?.fontSize ?? 14) * scale;
}

void main() {
  testWidgets('360x800 at 1.0: all six English labels are fully readable', (
    tester,
  ) async {
    const v = HarnessVariant(
      size: Size(360, 800),
      textScale: 1,
      locale: Locale('en'),
      brightness: Brightness.dark,
    );
    applyVariantView(tester, v);
    await tester.pumpWidget(_bar(v));
    await tester.pump();
    for (final label in _labels) {
      final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
      expect(
        paragraph.didExceedMaxLines,
        isFalse,
        reason: '$label is faded or truncated',
      );
      expect(
        _paintedFontSize(tester, label),
        greaterThanOrEqualTo(11),
        reason: '$label is squeezed below a readable size',
      );
      expect(find.text(label), findsOneWidget);
    }
    expectNoFrameworkExceptions(tester);
  });

  void expectAllLabelsWhole(WidgetTester tester, List<String> labels) {
    for (final label in labels) {
      expect(find.text(label), findsOneWidget, reason: '$label is hidden');
      final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
      expect(paragraph.didExceedMaxLines, isFalse, reason: '$label cut');
      expect(
        _paintedFontSize(tester, label),
        greaterThanOrEqualTo(10.4),
        reason: '$label is squeezed below the floor',
      );
    }
  }

  for (final c in [
    (const Size(360, 800), 1.0, 'en', _labels),
    (const Size(360, 800), 1.15, 'en', _labels),
    (const Size(360, 800), 1.0, 'ar', _arLabels),
    (const Size(320, 568), 1.0, 'en', _labels),
    (const Size(411, 800), 1.3, 'en', _labels),
  ]) {
    testWidgets('${c.$1.width.toInt()}dp ${c.$3} x${c.$2}: six labels, whole', (
      tester,
    ) async {
      final v = HarnessVariant(
        size: c.$1,
        textScale: c.$2,
        locale: Locale(c.$3),
        brightness: Brightness.dark,
      );
      applyVariantView(tester, v);
      await tester.pumpWidget(_bar(v, labels: c.$4));
      await tester.pump();
      expectAllLabelsWhole(tester, c.$4);
      expectNoFrameworkExceptions(tester);
    });
  }

  for (final c in [('ar', _arLabels), ('en_XA', _xaLabels)]) {
    testWidgets('320dp ${c.$1} x2.0: whole labels or icons only, no error', (
      tester,
    ) async {
      final v = HarnessVariant(
        size: const Size(320, 568),
        textScale: 2,
        locale: Locale(
          c.$1 == 'en_XA' ? 'en' : c.$1,
          c.$1 == 'en_XA' ? 'XA' : null,
        ),
        brightness: Brightness.dark,
      );
      applyVariantView(tester, v);
      await tester.pumpWidget(_bar(v, labels: c.$2));
      await tester.pump();
      final shown = c.$2.where((l) => find.text(l).evaluate().isNotEmpty);
      expect(shown.length, anyOf(0, c.$2.length));
      for (final l in shown) {
        expect(
          tester.renderObject<RenderParagraph>(find.text(l)).didExceedMaxLines,
          isFalse,
        );
      }
      expectNoFrameworkExceptions(tester);
    });
  }

  testWidgets('every variant: no overflow, no ellipsis, accessible', (
    tester,
  ) async {
    await pumpMatrix(
      tester,
      (v) => _bar(v),
      variants: harnessMatrix(),
      verify: (v) {
        // Either every label is shown whole, or none is (icons only).
        final shown = [
          for (final label in _labels)
            if (find.text(label).evaluate().isNotEmpty) label,
        ];
        expect(
          shown.length,
          anyOf(0, _labels.length),
          reason: 'labels must be all shown or all hidden in $v',
        );
        for (final label in shown) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.text(label),
          );
          expect(
            paragraph.didExceedMaxLines,
            isFalse,
            reason: '$label truncated in $v',
          );
        }
        return expectAccessible(tester);
      },
    );
  });

  testWidgets('only the current destination is announced as selected', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    const v = HarnessVariant(
      size: Size(360, 800),
      textScale: 1,
      locale: Locale('en'),
      brightness: Brightness.dark,
    );
    applyVariantView(tester, v);
    await tester.pumpWidget(_bar(v, sel: 2));
    await tester.pump();
    for (var i = 0; i < _labels.length; i++) {
      final node = tester.getSemantics(find.text(_labels[i]));
      expect(
        node.flagsCollection.isSelected,
        i == 2 ? Tristate.isTrue : Tristate.isFalse,
        reason: _labels[i],
      );
      // The full name, never a hint that says "selected".
      expect(node.label, _labels[i]);
      expect(node.hint, isEmpty);
    }
    handle.dispose();
  });

  testWidgets('labels that cannot fit give icons only, names kept in '
      'semantics', (tester) async {
    final handle = tester.ensureSemantics();
    const v = HarnessVariant(
      size: Size(320, 568),
      textScale: 2,
      locale: Locale('en'),
      brightness: Brightness.dark,
    );
    applyVariantView(tester, v);
    const long = [
      'Dashboard overview of everything',
      'Series and shows',
      'Movies and films',
      'Torrents',
      'Set',
    ];
    await tester.pumpWidget(_bar(v, labels: long));
    await tester.pump();
    for (final label in long) {
      expect(find.text(label), findsNothing);
      final node = tester.getSemantics(find.bySemanticsLabel(label));
      expect(node.label, label);
      // The tooltip stays out of the semantics: TalkBack would read the name
      // twice.
      expect(node.tooltip, isEmpty, reason: label);
    }
    expect(find.byType(Tooltip), findsNWidgets(long.length));
    await expectAccessible(tester);
    expectNoFrameworkExceptions(tester);
    handle.dispose();
  });
}
