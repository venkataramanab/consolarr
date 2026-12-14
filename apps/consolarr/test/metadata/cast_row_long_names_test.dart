// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/src/metadata/cast_row.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

/// F31: long cast names wrap to two lines and end in an ellipsis; nothing is
/// clipped by the row, including names with no spaces and very large text.
void main() {
  final names = [
    'Bartholomew Maximilian Fitzgerald-Worthington the Third',
    // No break opportunity at all.
    'Supercalifragilisticexpialidociousnessname',
    'Ab',
  ];
  final roles = [
    'Captain of the Fictional Starship and Narrator of the Prologue',
    'Herself',
    null,
  ];
  final entries = [
    for (var i = 0; i < names.length; i++)
      CastEntry(name: names[i], role: roles[i]),
  ];

  RenderParagraph paragraph(WidgetTester tester, String text) => tester
      .renderObject<RenderParagraph>(find.text(text, skipOffstage: false));

  testWidgets('long names take at most two lines, ellipsised, unclipped', (
    tester,
  ) async {
    await pumpMatrix(
      tester,
      (v) => harnessApp(
        v,
        Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: CastRow(entries: entries),
          ),
        ),
      ),
      variants: harnessMatrix(
        sizes: const [Size(360, 800)],
        textScales: const [1.0, 1.3, 2.0],
        brightnesses: const [Brightness.dark],
      ),
      verify: (v) async {
        final row = tester.getRect(find.byType(CastRow));
        for (final name in names) {
          final p = paragraph(tester, name);
          final lineHeight = p.preferredLineHeight;
          expect(
            p.size.height,
            lessThanOrEqualTo(lineHeight * 2 + 0.5),
            reason: '$name is at most two lines ($v)',
          );
          final rect = tester.getRect(find.text(name, skipOffstage: false));
          expect(
            rect.bottom,
            lessThanOrEqualTo(row.bottom + 0.01),
            reason: '$name is not clipped by the row ($v)',
          );
        }
        // The long names really are cut, with an ellipsis.
        expect(paragraph(tester, names[0]).didExceedMaxLines, isTrue);
        expect(paragraph(tester, names[1]).size.height, greaterThan(0));
        for (final role in roles.nonNulls) {
          expect(
            tester.getRect(find.text(role, skipOffstage: false)).bottom,
            lessThanOrEqualTo(row.bottom + 0.01),
            reason: 'role "$role" is not clipped ($v)',
          );
        }
        await expectAccessible(tester);
      },
    );
  });

  testWidgets('at large text, ordinary names are not cut mid-word', (
    tester,
  ) async {
    const short = [
      CastEntry(name: 'Ana Example', role: 'The Lead'),
      CastEntry(name: 'Bartholomew Example', role: 'Herself'),
    ];
    await pumpMatrix(
      tester,
      (v) => harnessApp(v, Scaffold(body: CastRow(entries: short))),
      variants: harnessMatrix(
        sizes: const [Size(320, 568), Size(360, 800)],
        textScales: const [1.0, 1.3, 2.0],
        locales: const [Locale('en')],
        brightnesses: const [Brightness.dark],
      ),
      verify: (v) async {
        for (final e in short) {
          expect(
            paragraph(tester, e.name).didExceedMaxLines,
            isFalse,
            reason: '${e.name} is shown whole ($v)',
          );
          expect(
            paragraph(tester, e.role!).didExceedMaxLines,
            isFalse,
            reason: '${e.role} is shown whole ($v)',
          );
        }
        // "Bartholomew" fits on one line: the card is at least as wide as
        // the longest word of an ordinary name.
        final longestWord = paragraph(tester, 'Bartholomew Example')
            .getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 11),
            );
        expect(
          longestWord.map((b) => b.top).toSet(),
          hasLength(1),
          reason: 'Bartholomew is not broken across lines ($v)',
        );
        await expectAccessible(tester);
      },
    );
  });

  testWidgets('a name with no spaces breaks onto a second line', (
    tester,
  ) async {
    await pumpMatrix(
      tester,
      (v) => harnessApp(v, Scaffold(body: CastRow(entries: entries))),
      variants: const [
        HarnessVariant(
          size: Size(360, 800),
          textScale: 1,
          locale: Locale('en'),
          brightness: Brightness.dark,
        ),
      ],
      verify: (v) async {
        final p = paragraph(tester, names[1]);
        // Two lines, not one line cut off mid-word at the card edge.
        expect(p.size.height, greaterThan(p.preferredLineHeight * 1.5));
        expect(p.size.width, lessThanOrEqualTo(96));
        await expectAccessible(tester);
      },
    );
  });

  testWidgets('nonlinear text scaling (as on Android 14): the card follows the '
      'scaled text size, so names are not cut and nothing is clipped', (
    tester,
  ) async {
    const short = [
      CastEntry(name: 'Bartholomew Example', role: 'Herself'),
      CastEntry(name: 'Ana Example', role: 'The Lead'),
    ];
    await pumpMatrix(
      tester,
      (v) => harnessApp(
        v,
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const _CompressingScaler()),
            child: Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: CastRow(entries: [...short, ...entries]),
              ),
            ),
          ),
        ),
      ),
      variants: harnessMatrix(
        sizes: const [Size(360, 800)],
        textScales: const [1.0],
        locales: const [Locale('en'), Locale('ar')],
        brightnesses: const [Brightness.dark],
      ),
      verify: (v) async {
        final row = tester.getRect(find.byType(CastRow));
        for (final e in short) {
          expect(
            paragraph(tester, e.name).didExceedMaxLines,
            isFalse,
            reason: '${e.name} is shown whole ($v)',
          );
        }
        final longestWord = paragraph(tester, 'Bartholomew Example')
            .getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 11),
            );
        expect(
          longestWord.map((b) => b.top).toSet(),
          hasLength(1),
          reason: 'Bartholomew is not broken across lines ($v)',
        );
        // Every card that is built (the cache extent included).
        final texts = find.descendant(
          of: find.byType(CastRow),
          matching: find.byType(Text),
          skipOffstage: false,
        );
        expect(texts.evaluate().length, greaterThanOrEqualTo(4));
        for (final e in texts.evaluate()) {
          final box = e.renderObject! as RenderBox;
          final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
          expect(
            bottom,
            lessThanOrEqualTo(row.bottom + 0.01),
            reason: '"${(e.widget as Text).data}" is not clipped ($v)',
          );
        }
        await expectAccessible(tester);
      },
    );
  });
}

/// A nonlinear scaler like Android 14's: body text doubles, large sizes grow
/// far less (a 96 logical pixel length only by a quarter).
class _CompressingScaler extends TextScaler {
  const _CompressingScaler();

  @override
  double scale(double fontSize) =>
      fontSize <= 24 ? fontSize * 2 : 48 + (fontSize - 24) * 0.25;

  @override
  double get textScaleFactor => 2;
}
