// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/dashboard/application/dashboard_models.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'screen_support.dart';
import 'support.dart';

/// F11: the Upcoming subtitle (release kind and day) may take two lines, so
/// the longest availability text is shown whole, and a screen reader always
/// hears all of it.
void main() {
  final radarr = connection(ServiceKind.radarr, 'r', FakeServer());
  final sonarr = connection(ServiceKind.sonarr, 's', FakeServer());
  // The furthest day the card shows: "in 14 days" (Arabic "many" form).
  final lastDay = DateTime.utc(2026, 3, 24);

  final movie = mediaItem(
    'mv:1',
    title: 'Example Movie',
    from: radarr,
    day: lastDay,
    release: MovieRelease.digital,
  );
  final episode = mediaItem(
    'ep:1',
    from: sonarr,
    day: lastDay,
    season: 12,
    episode: 24,
  );

  Widget app(HarnessVariant v) => dashboardApp(
    v,
    Env(),
    connections: {ServiceKind.radarr: radarr, ServiceKind.sonarr: sonarr},
    sources: {
      ServiceKind.radarr: CountingSource(upcoming: Result.ok([movie])).source,
      ServiceKind.sonarr: CountingSource(upcoming: Result.ok([episode])).source,
    },
  );

  testWidgets('the longest availability text is shown whole', (tester) async {
    await pumpMatrix(
      tester,
      app,
      variants: harnessMatrix(
        sizes: const [Size(320, 568), Size(412, 915)],
        textScales: const [1.0, 1.3],
        locales: const [Locale('en'), Locale('ar')],
        brightnesses: const [Brightness.dark],
      ),
      verify: (v) async {
        final l10n = await AppLocalizations.delegate.load(v.locale);
        final days = l10n.dashboardDayInDays(14);
        final subtitles = [
          l10n.dashboardItemSubtitle(l10n.dashboardMovieDigital, days),
          l10n.dashboardItemSubtitle(l10n.dashboardEpisodeCode(12, 24), days),
        ];
        for (final s in subtitles) {
          final finder = find.text(s, skipOffstage: false);
          expect(finder, findsOneWidget, reason: '"$s" is on screen ($v)');
          final p = tester.renderObject<RenderParagraph>(finder);
          expect(
            p.didExceedMaxLines,
            isFalse,
            reason: '"$s" is not truncated ($v)',
          );
        }
        await expectAccessible(tester);
      },
    );
  });

  testWidgets('a screen reader hears the whole subtitle at any text size', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpMatrix(
      tester,
      app,
      variants: harnessMatrix(
        sizes: const [Size(320, 568)],
        textScales: const [2.0],
        locales: const [Locale('en'), Locale('ar')],
        brightnesses: const [Brightness.dark],
      ),
      verify: (v) async {
        final l10n = await AppLocalizations.delegate.load(v.locale);
        final s = l10n.dashboardItemSubtitle(
          l10n.dashboardMovieDigital,
          l10n.dashboardDayInDays(14),
        );
        expect(
          find.bySemanticsLabel(RegExp(RegExp.escape(s))),
          findsOneWidget,
          reason: 'the poster announces "$s" ($v)',
        );
      },
    );
    handle.dispose();
  });

  testWidgets('no poster text is cut by the card edge, at any text size', (
    tester,
  ) async {
    await pumpMatrix(
      tester,
      app,
      variants: harnessMatrix(
        sizes: const [Size(320, 568), Size(412, 915)],
        textScales: const [1.0, 1.3, 2.0],
        locales: const [Locale('en'), Locale('ar')],
        brightnesses: const [Brightness.dark],
      ),
      verify: (v) async {
        final cards = find.byType(PosterCard, skipOffstage: false);
        expect(cards, findsWidgets, reason: '$v');
        for (final card in cards.evaluate()) {
          final cardBox = card.renderObject! as RenderBox;
          final cardTop = cardBox.localToGlobal(Offset.zero).dy;
          final cardBottom = cardTop + cardBox.size.height;
          final texts = find.descendant(
            of: find.byWidget(card.widget),
            matching: find.byType(RichText),
            skipOffstage: false,
          );
          expect(texts, findsWidgets, reason: 'the title shows ($v)');
          for (final t in texts.evaluate()) {
            final box = t.renderObject! as RenderBox;
            final top = box.localToGlobal(Offset.zero).dy;
            expect(
              top,
              greaterThanOrEqualTo(cardTop - 0.01),
              reason: 'text starts inside its card ($v)',
            );
            expect(
              top + box.size.height,
              lessThanOrEqualTo(cardBottom + 0.01),
              reason: 'text ends inside its card ($v)',
            );
          }
        }
        await expectAccessible(tester);
      },
    );
  });
}
