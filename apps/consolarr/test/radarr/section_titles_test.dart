// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/radarr/presentation/queue_page.dart';
import 'package:consolarr/features/radarr/presentation/radarr_sections.dart';
import 'package:consolarr/features/shell/presentation/floating_top_bar_scaffold.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'harness.dart';
import 'support.dart';

/// F26: each Radarr section names itself in the top bar. F25: an empty queue
/// shows a download icon, not a check mark.
void main() {
  final sections = <(String, Widget, String Function(AppLocalizations))>[
    ('library', const RadarrLibraryScreen(), (l) => l.radarrTitle),
    ('calendar', const RadarrCalendarScreen(), (l) => l.radarrCalendarTitle),
    ('queue', const RadarrQueueScreen(), (l) => l.radarrQueueTitle),
    ('missing', const RadarrMissingScreen(), (l) => l.radarrMissingTitle),
  ];

  for (final (name, screen, title) in sections) {
    testWidgets('the $name section has its own title', (tester) async {
      await pumpMatrix(
        tester,
        (v) => radarrApp(v, FakeRadarrApi(), screen),
        variants: [...phone, ...stress],
        verify: (v) async {
          final l10n = await AppLocalizations.delegate.load(v.locale);
          final bar = tester.widget<FloatingTopBarScaffold>(
            find.byType(FloatingTopBarScaffold),
          );
          expect(bar.title, title(l10n), reason: '$name ($v)');
          await expectAccessible(tester);
        },
      );
    });
  }

  test('the titles differ from each other', () async {
    for (final locale in const [Locale('en'), Locale('ar')]) {
      final l10n = await AppLocalizations.delegate.load(locale);
      final titles = {for (final (_, _, t) in sections) t(l10n)};
      expect(titles, hasLength(4), reason: '$locale');
    }
  });

  testWidgets('an empty queue shows a download icon, not a check mark', (
    tester,
  ) async {
    await pumpMatrix(
      tester,
      (v) => radarrApp(
        v,
        FakeRadarrApi(),
        const QueuePage(padding: EdgeInsets.zero),
      ),
      variants: phone,
      verify: (v) async {
        final empty = tester.widget<EmptyState>(find.byType(EmptyState));
        expect(empty.icon, Icons.downloading_outlined);
        expect(find.byIcon(Icons.download_done), findsNothing);
        await expectAccessible(tester);
      },
    );
  });
}
