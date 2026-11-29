// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/radarr/presentation/missing_page.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'harness.dart';
import 'support.dart';

const _pad = EdgeInsets.fromLTRB(16, 60, 16, 88);

void main() {
  testWidgets('Missing rows: the title uses the row, the search action sits '
      'at its end (ltr and rtl)', (tester) async {
    final api = FakeRadarrApi(
      moviesResult: Result.ok([
        fakeMovie(
          1,
          title: 'An Example Movie With A Rather Long Title That Wraps',
          hasFile: false,
          digital: DateTime.utc(2020),
        ),
      ]),
    );
    for (final locale in const [Locale('en'), Locale('ar')]) {
      final v = HarnessVariant(
        size: const Size(360, 800),
        textScale: 1,
        locale: locale,
        brightness: Brightness.dark,
      );
      await pumpMatrix(
        tester,
        (v) => radarrApp(v, api, const MissingPage(padding: _pad)),
        variants: [v],
      );
      final tile = tester.getRect(find.byType(MediaListTile));
      final action = tester.getRect(
        find
            .descendant(
              of: find.byType(MediaListTile),
              matching: find.byType(IconButton),
            )
            .first,
      );
      final title = tester.getRect(
        find.textContaining('An Example Movie').first,
      );
      if (v.isRtl) {
        expect(action.left, closeTo(tile.left + 8, 1), reason: '$locale');
      } else {
        expect(action.right, closeTo(tile.right - 8, 1), reason: '$locale');
      }
      expect(
        title.width,
        greaterThan((tile.width - 16 - action.width - 8) * 0.8),
        reason: 'title wraps at about half the row in $locale',
      );
    }
  });

  testWidgets('Missing rows: full matrix, no overflow, accessible', (
    tester,
  ) async {
    final api = FakeRadarrApi(
      moviesResult: Result.ok([
        for (var i = 0; i < 4; i++)
          fakeMovie(
            i + 1,
            title: 'Example Movie $i',
            hasFile: false,
            digital: DateTime.utc(2020),
          ),
      ]),
    );
    await pumpMatrix(
      tester,
      (v) => radarrApp(v, api, const MissingPage(padding: _pad)),
      variants: harnessMatrix(),
      verify: (v) => expectAccessible(tester),
    );
  });
}
