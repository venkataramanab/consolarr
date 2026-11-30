// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/design_system.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support/host.dart';

const _title = 'An Example Movie With A Rather Long Title That Wraps';

Widget _tile({Widget? trailing, Widget? leading}) => MediaListTile(
  title: _title,
  metadata: const ['2021', 'Released'],
  trailing: trailing,
  leading: leading,
  onTap: () {},
);

Widget _search() => IconButton(
  tooltip: 'Search',
  icon: const Icon(Icons.search),
  onPressed: () {},
);

/// Real status words from the app's ARB files, by locale.
const _chipLabels = {
  'en': ['Downloading', 'Downloaded', 'Continuing', 'Premiere', 'Missing'],
  'ar': ['قيد التنزيل', 'تم التنزيل', 'مستمر', 'العرض الأول', 'مفقود'],
};

/// The text offset at which each line of [p] ends.
List<int> _lineEnds(RenderParagraph p, int length) {
  final tops = <double>{
    for (final box in p.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: length),
    ))
      box.top.roundToDouble(),
  }.toList()..sort();
  final ends = <int>[];
  for (final top in tops) {
    final y = top + 2;
    final a = p.getPositionForOffset(Offset(-1000, y)).offset;
    final b = p.getPositionForOffset(Offset(1000, y)).offset;
    ends.add(a > b ? a : b);
  }
  return ends;
}

/// True when every line of [p] ends at a word boundary (or the text end).
bool _breaksOnlyBetweenWords(RenderParagraph p, String text) {
  for (final end in _lineEnds(p, text.length)) {
    if (end < text.length && text[end - 1] != ' ' && text[end] != ' ') {
      return false;
    }
  }
  return true;
}

void _statusChipMatrix() {
  for (final locale in ['en', 'ar']) {
    for (final width in [320.0, 360.0, 411.0]) {
      for (final scale in [1.0, 1.15, 1.3, 1.5, 2.0]) {
        testWidgets('chips never break a word, title keeps room: '
            '$locale ${width.toInt()}dp x$scale', (tester) async {
          final v = HarnessVariant(
            size: Size(width, 800),
            textScale: scale,
            locale: Locale(locale),
            brightness: Brightness.dark,
          );
          applyVariantView(tester, v);
          for (final label in _chipLabels[locale]!) {
            await tester.pumpWidget(
              hostApp(
                v,
                MediaListTile(
                  title: 'Example Show 1',
                  metadata: const ['2021', 'Released'],
                  leading: const ArtworkPlaceholder(),
                  trailing: StatusChip(
                    label: label,
                    icon: Icons.info_outline,
                    tone: StatusTone.info,
                  ),
                  onTap: () {},
                ),
              ),
            );
            expectNoFrameworkExceptions(tester);
            final chipText = tester.renderObject<RenderParagraph>(
              find.descendant(
                of: find.byType(StatusChip),
                matching: find.text(label),
              ),
            );
            expect(
              _breaksOnlyBetweenWords(chipText, label),
              isTrue,
              reason: '$label breaks inside a word',
            );
            final title = tester.renderObject<RenderParagraph>(
              find.text('Example Show 1'),
            );
            expect(
              title.didExceedMaxLines,
              isFalse,
              reason: 'the title is cut next to $label',
            );
            // The title keeps at least 8 characters on its first line.
            expect(
              _lineEnds(title, 14).first,
              greaterThanOrEqualTo(8),
              reason: 'title',
            );
          }
        });
      }
    }
  }
}

void main() {
  _statusChipMatrix();
  testWidgets('the text uses the room the trailing action leaves, not half '
      'the row', (tester) async {
    const v = HarnessVariant(
      size: Size(360, 800),
      textScale: 1,
      locale: Locale('en'),
      brightness: Brightness.dark,
    );
    applyVariantView(tester, v);
    await tester.pumpWidget(hostApp(v, _tile(trailing: _search())));
    final tile = tester.getRect(find.byType(MediaListTile));
    final text = tester.getRect(find.text(_title));
    final icon = tester.getRect(find.byType(IconButton));
    // Padding 8, a 48dp action, a gap of 8: the title can reach to 8dp short
    // of the action.
    expect(
      text.width,
      greaterThan((tile.width - 16 - icon.width - 8) * 0.85),
      reason: 'the title wraps at about half the row',
    );
    // The action sits at the end of the row.
    expect(icon.right, closeTo(tile.right - 8, 1));
  });

  testWidgets('RTL: the action sits at the start edge (left) and the text '
      'fills the rest', (tester) async {
    const v = HarnessVariant(
      size: Size(360, 800),
      textScale: 1,
      locale: Locale('ar'),
      brightness: Brightness.dark,
    );
    applyVariantView(tester, v);
    await tester.pumpWidget(hostApp(v, _tile(trailing: _search())));
    final tile = tester.getRect(find.byType(MediaListTile));
    final icon = tester.getRect(find.byType(IconButton));
    expect(icon.left, closeTo(tile.left + 8, 1));
    final text = tester.getRect(find.text(_title));
    expect(text.width, greaterThan((tile.width - 16 - icon.width - 8) * 0.85));
  });

  testWidgets('a wide trailing badge is capped so the title keeps at least '
      'half the row at x1.0', (tester) async {
    const v = HarnessVariant(
      size: Size(320, 568),
      textScale: 1,
      locale: Locale('en'),
      brightness: Brightness.dark,
    );
    applyVariantView(tester, v);
    await tester.pumpWidget(
      hostApp(
        v,
        _tile(
          trailing: const StatusChip(
            label: 'A very long status label that cannot fit',
            icon: Icons.info_outline,
            tone: StatusTone.info,
          ),
        ),
      ),
    );
    expectNoFrameworkExceptions(tester);
    final tile = tester.getRect(find.byType(MediaListTile));
    expect(
      tester.getRect(find.byType(StatusChip)).width,
      lessThanOrEqualTo(tile.width / 2 + 1),
    );
  });

  for (final width in [320.0, 360.0]) {
    testWidgets('${width.toInt()}dp x2.0: the title keeps its room and the '
        'chip never breaks a word', (tester) async {
      final v = HarnessVariant(
        size: Size(width, 800),
        textScale: 2,
        locale: const Locale('en'),
        brightness: Brightness.dark,
      );
      applyVariantView(tester, v);
      await tester.pumpWidget(
        hostApp(
          v,
          _tile(
            leading: const ArtworkPlaceholder(),
            trailing: const StatusChip(
              label: 'Downloading',
              icon: Icons.info_outline,
              tone: StatusTone.info,
            ),
          ),
        ),
      );
      expectNoFrameworkExceptions(tester);
      final title = tester.renderObject<RenderParagraph>(find.text(_title));
      // Visible characters on the first line, ellipsis aside.
      final firstLineChars = title
          .getPositionForOffset(Offset(title.size.width, 4))
          .offset;
      expect(firstLineChars, greaterThanOrEqualTo(10), reason: 'title');
      // The chip is below the metadata and its word is on one line.
      final chipText = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byType(StatusChip),
          matching: find.text('Downloading'),
        ),
      );
      expect(
        chipText
            .getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 11),
            )
            .length,
        1,
        reason: 'chip word is on one line',
      );
      expect(chipText.didExceedMaxLines, isFalse);
      expect(
        tester.getTopLeft(find.byType(StatusChip)).dy,
        greaterThan(tester.getBottomLeft(find.text('2021 · Released')).dy - 1),
      );
    });
  }

  testWidgets('x1.0: the trailing widget stays beside the text', (
    tester,
  ) async {
    const v = HarnessVariant(
      size: Size(360, 800),
      textScale: 1,
      locale: Locale('en'),
      brightness: Brightness.dark,
    );
    applyVariantView(tester, v);
    await tester.pumpWidget(
      hostApp(
        v,
        _tile(
          leading: const ArtworkPlaceholder(),
          trailing: const StatusChip(label: 'Missing', icon: Icons.warning),
        ),
      ),
    );
    final chip = tester.getRect(find.byType(StatusChip));
    final text = tester.getRect(find.text(_title));
    expect(chip.left, greaterThan(text.right - 1));
    final remaining =
        tester.getRect(find.byType(MediaListTile)).width - 16 - 60;
    expect(chip.width, lessThanOrEqualTo(remaining * 0.4 + 1));
  });

  testWidgets('every variant: no overflow, accessible, with and without a '
      'trailing action', (tester) async {
    for (final trailing in <Widget?>[null, _search()]) {
      await pumpMatrix(
        tester,
        (v) => hostApp(v, _tile(trailing: trailing)),
        verify: (v) => expectAccessible(tester),
      );
    }
  });
}
