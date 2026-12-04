// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:arr_api/arr_api.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'fakes.dart';
import 'library_harness.dart';
import 'sections_support.dart';
import 'support.dart';

/// The bottom bar of sections in the real shell: four labelled sections (names
/// as text, icons only at the smallest width in en_XA), the open one marked,
/// and Add as the trailing button.
void main() {
  ScriptedSonarrApi api() =>
      ScriptedSonarrApi(seriesResult: Result.ok(fakeSeriesList(6)))
        ..queueResult = Result.ok([
          fakeQueueItem(1),
          fakeQueueItem(2, title: 'Example.Other.Show.S01E02'),
        ])
        ..calendarResult = Result.ok([
          fakeEpisode(1, airs: DateTime.utc(2026, 5, 2, 20)),
          fakeEpisode(2, airs: DateTime.utc(2026, 5, 3, 20)),
        ])
        ..wantedResult = Result.ok(
          ArrPage(
            records: [fakeEpisode(3), fakeEpisode(4, number: 5)],
            pageSize: 50,
            totalRecords: 2,
          ),
        );

  Future<void> shoot(
    WidgetTester tester,
    HarnessVariant v,
    String location,
    String file,
  ) async {
    applyVariantView(tester, v);
    await tester.pumpWidget(
      sonarrSectionsApp(
        v,
        api(),
        location: location,
        library: FakeLibraryNotifier(dataState(fakeSeriesList(6))),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$file'),
    );
  }

  testWidgets('golden: sections bar on the library (en, dark)', (tester) async {
    await shoot(
      tester,
      const HarnessVariant(
        size: Size(360, 800),
        textScale: 1,
        locale: Locale('en'),
        brightness: Brightness.dark,
      ),
      '/sonarr',
      'sonarr_sections_library_en_dark_360x800.png',
    );
  });

  testWidgets('golden: sections bar on the queue (ar, light, 320dp)', (
    tester,
  ) async {
    await shoot(
      tester,
      const HarnessVariant(
        size: Size(320, 568),
        textScale: 1,
        locale: Locale('ar'),
        brightness: Brightness.light,
      ),
      '/sonarr/queue',
      'sonarr_sections_queue_ar_light_320x568.png',
    );
  });

  testWidgets('golden: sections bar on the calendar (en_XA, dark, 320dp)', (
    tester,
  ) async {
    await shoot(
      tester,
      const HarnessVariant(
        size: Size(320, 568),
        textScale: 1,
        locale: Locale('en', 'XA'),
        brightness: Brightness.dark,
      ),
      '/sonarr/calendar',
      'sonarr_sections_calendar_xa_dark_320x568.png',
    );
  });

  testWidgets('golden: sections bar on missing (en, light, 412x915)', (
    tester,
  ) async {
    await shoot(
      tester,
      const HarnessVariant(
        size: Size(412, 915),
        textScale: 1,
        locale: Locale('en'),
        brightness: Brightness.light,
      ),
      '/sonarr/missing',
      'sonarr_sections_missing_en_light_412x915.png',
    );
  });
}
