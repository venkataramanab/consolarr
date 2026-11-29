// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'support/host.dart';

/// The three badges a missing, unmonitored movie carries.
List<Widget> _badges() => const [
  PosterBadge(
    icon: Icons.error_outline,
    tone: StatusTone.warning,
    label: 'Missing',
  ),
  PosterBadge(
    icon: Icons.local_movies_outlined,
    tone: StatusTone.info,
    semanticsLabel: 'In cinemas',
  ),
  PosterBadge(icon: Icons.bookmark_border, semanticsLabel: 'Unmonitored'),
];

Widget _card({List<Widget>? badges}) => SizedBox(
  width: 164,
  child: PosterCard(
    title: 'Example Movie With A Rather Long Title',
    subtitle: '1993',
    badges: badges ?? _badges(),
  ),
);

void main() {
  testWidgets('badges stay in a thin strip: at most a fifth of the poster '
      '(a quarter at text scale 2.0)', (tester) async {
    for (final scale in [1.0, 2.0]) {
      final v = HarnessVariant(
        size: const Size(360, 800),
        textScale: scale,
        locale: const Locale('en'),
        brightness: Brightness.dark,
      );
      applyVariantView(tester, v);
      await tester.pumpWidget(hostApp(v, _card()));
      final card = tester.getRect(find.byType(PosterCard));
      var bottom = card.top;
      for (final e in find.byType(PosterBadge).evaluate()) {
        final r = tester.getRect(find.byWidget(e.widget));
        if (r.bottom > bottom) bottom = r.bottom;
      }
      final covered = (bottom - card.top) / card.height;
      expect(
        covered,
        lessThanOrEqualTo(scale == 1.0 ? 0.2 : 0.25),
        reason: 'badges cover ${(covered * 100).round()}% at scale $scale',
      );
    }
  });

  testWidgets('a badge is icon plus text, or an icon that must be named '
      '(never colour alone)', (tester) async {
    const v = HarnessVariant(
      size: Size(360, 800),
      textScale: 1,
      locale: Locale('en'),
      brightness: Brightness.dark,
    );
    applyVariantView(tester, v);
    await tester.pumpWidget(hostApp(v, _card()));
    expect(find.text('Missing'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(find.byIcon(Icons.local_movies_outlined), findsOneWidget);
    expect(find.byIcon(Icons.bookmark_border), findsOneWidget);
    // An icon-only badge without a name is a programming error.
    expect(() => PosterBadge(icon: Icons.circle), throwsAssertionError);
    // Standing alone, a badge is announced by its name.
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      hostApp(
        v,
        const PosterBadge(
          icon: Icons.local_movies_outlined,
          semanticsLabel: 'In cinemas',
        ),
      ),
    );
    expect(find.bySemanticsLabel('In cinemas'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('every variant: badges fit, no overflow, accessible', (
    tester,
  ) async {
    await pumpMatrix(
      tester,
      (v) => hostApp(v, _card()),
      verify: (v) => expectAccessible(tester),
    );
  });
}
