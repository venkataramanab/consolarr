// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'sections_support.dart';
import 'support.dart';

/// The bottom bar of sections in the real shell: four labelled sections, the
/// open one marked, and Add as the trailing button.
void main() {
  FakeRadarrApi api() => FakeRadarrApi(moviesResult: Result.ok(fakeMovies(6)))
    ..queueResult = Result.ok([
      fakeQueueItem(1, movieId: 1),
      fakeQueueItem(2, movieId: 2, title: 'Example.Other.Movie.2025'),
    ]);

  testWidgets('golden: sections bar on the library (en, dark)', (tester) async {
    const v = HarnessVariant(
      size: Size(360, 800),
      textScale: 1,
      locale: Locale('en'),
      brightness: Brightness.dark,
    );
    applyVariantView(tester, v);
    await tester.pumpWidget(sectionsApp(v, api()));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/radarr_sections_library_en_dark_360x800.png'),
    );
  });

  testWidgets('golden: sections bar on the queue (ar, light, 320dp)', (
    tester,
  ) async {
    const v = HarnessVariant(
      size: Size(320, 568),
      textScale: 1,
      locale: Locale('ar'),
      brightness: Brightness.light,
    );
    applyVariantView(tester, v);
    await tester.pumpWidget(sectionsApp(v, api(), location: '/radarr/queue'));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/radarr_sections_queue_ar_light_320x568.png'),
    );
  });
}
