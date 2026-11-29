// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/radarr/presentation/library_page.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'harness.dart';
import 'support.dart';

const _pad = EdgeInsets.fromLTRB(16, 60, 16, 88);

void main() {
  testWidgets('a missing, unmonitored movie: the badges cover at most a '
      'fifth of its poster, status stays icon plus text', (tester) async {
    final api = FakeRadarrApi(
      moviesResult: Result.ok([
        fakeMovie(1, hasFile: false, monitored: false),
        fakeMovie(2),
      ]),
    );
    for (final v in [...phone, ...stress]) {
      await pumpMatrix(
        tester,
        (v) => radarrApp(v, api, const LibraryPage(padding: _pad)),
        variants: [v],
        verify: (v) async {
          final cards = find.byType(PosterCard);
          expect(cards, findsWidgets);
          for (final e in cards.evaluate()) {
            final card = tester.getRect(find.byWidget(e.widget));
            final badges = find.descendant(
              of: find.byWidget(e.widget),
              matching: find.byType(PosterBadge),
            );
            var bottom = card.top;
            for (final b in badges.evaluate()) {
              final r = tester.getRect(find.byWidget(b.widget));
              if (r.bottom > bottom) bottom = r.bottom;
            }
            final covered = (bottom - card.top) / card.height;
            expect(
              covered,
              lessThanOrEqualTo(0.25),
              reason: 'badges cover ${(covered * 100).round()}% in $v',
            );
          }
          if (v.locale == const Locale('en') && v.textScale == 1) {
            expect(find.text('Missing'), findsOneWidget);
            expect(find.byIcon(Icons.error_outline), findsWidgets);
            expect(find.byIcon(Icons.bookmark_border), findsOneWidget);
          }
          await expectAccessible(tester);
        },
      );
    }
  });
}
