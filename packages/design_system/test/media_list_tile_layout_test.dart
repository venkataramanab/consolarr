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

void main() {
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
