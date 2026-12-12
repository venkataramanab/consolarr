// SPDX-License-Identifier: GPL-3.0-or-later

// The Calendar's release-type chips. All three types start picked and each
// chip shows its own state by its fill (F15: no check mark over the type
// icon). Unpicking every type is allowed and says so, with "Show all" (F27,
// decision D4). The chips keep a gap under the top bar that grows with the
// text size (F32). F10: adding a movie reads a calendar already loaded again.

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/radarr/application/radarr_providers.dart';
import 'package:consolarr/features/radarr/presentation/calendar_page.dart';
import 'package:consolarr/features/radarr/presentation/common.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'harness.dart';
import 'support.dart';
import 'switching.dart';

const _pad = EdgeInsets.fromLTRB(16, 60, 16, 88);

final _movies = [
  fakeMovie(1, title: 'Cinema One', inCinemas: DateTime.utc(2026, 5, 3)),
  fakeMovie(2, title: 'Digital Two', digital: DateTime.utc(2026, 5, 3)),
  fakeMovie(3, title: 'Disc Three', physical: DateTime.utc(2026, 6, 1)),
];

FilterChip _chip(WidgetTester tester, String label) => tester.widget(
  find.ancestor(of: find.text(label), matching: find.byType(FilterChip)).first,
);

Future<void> _tapChip(WidgetTester tester, String label) async {
  await tester.tap(
    find
        .ancestor(of: find.text(label), matching: find.byType(FilterChip))
        .first,
  );
  await tester.pumpAndSettle();
}

void main() {
  group('calendar types', () {
    test('all picked at first; unpicking the last leaves none', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final n = c.read(calendarTypesProvider.notifier);
      expect(c.read(calendarTypesProvider), {...ReleaseType.values});
      n.toggle(ReleaseType.cinema);
      expect(c.read(calendarTypesProvider), {
        ReleaseType.digital,
        ReleaseType.physical,
      });
      n
        ..toggle(ReleaseType.digital)
        ..toggle(ReleaseType.physical);
      // Empty is allowed and stays empty.
      expect(c.read(calendarTypesProvider), isEmpty);
      n.showAll();
      expect(c.read(calendarTypesProvider), {...ReleaseType.values});
    });

    test('no type picked lists nothing', () {
      final m = fakeMovie(1, inCinemas: DateTime.utc(2026, 5, 2));
      expect(calendarEntries([m], const {}), isEmpty);
    });
  });

  group('calendar chips', () {
    testWidgets('open with every type picked, shown by fill, not a check '
        'mark over the icon', (tester) async {
      final api = FakeRadarrApi()..calendarResult = Result.ok(_movies);
      await pumpMatrix(
        tester,
        (v) => radarrApp(v, api, const CalendarPage(padding: _pad)),
        variants: phone,
      );
      for (final t in ['Cinema', 'Digital', 'Disc']) {
        final chip = _chip(tester, t);
        expect(chip.selected, isTrue, reason: t);
        expect(chip.showCheckmark, isFalse, reason: t);
        expect(chip.avatar, isNotNull, reason: t);
      }
      expect(find.text('Cinema One'), findsOneWidget);
      expect(find.text('Digital Two'), findsOneWidget);
      expect(find.text('Disc Three'), findsOneWidget);
    });

    testWidgets('unpicking a type hides its releases', (tester) async {
      final api = FakeRadarrApi()..calendarResult = Result.ok(_movies);
      await pumpMatrix(
        tester,
        (v) => radarrApp(v, api, const CalendarPage(padding: _pad)),
        variants: phone,
      );
      await _tapChip(tester, 'Cinema');
      expect(_chip(tester, 'Cinema').selected, isFalse);
      expect(find.text('Cinema One'), findsNothing);
      expect(find.text('Digital Two'), findsOneWidget);
      // Picked and unpicked chips side by side.
      await expectAccessible(tester);
    });

    testWidgets('no type picked says so, and "Show all" brings them back', (
      tester,
    ) async {
      final api = FakeRadarrApi()..calendarResult = Result.ok(_movies);
      await pumpMatrix(
        tester,
        (v) => radarrApp(v, api, const CalendarPage(padding: _pad)),
        variants: phone,
      );
      for (final t in ['Cinema', 'Digital', 'Disc']) {
        await _tapChip(tester, t);
      }
      expect(find.text('No release types selected'), findsOneWidget);
      expect(find.text('No releases in this period'), findsNothing);
      expect(find.text('Cinema One'), findsNothing);
      await expectAccessible(tester);

      await tester.tap(find.text('Show all'));
      await tester.pumpAndSettle();
      expect(find.text('No release types selected'), findsNothing);
      for (final t in ['Cinema', 'Digital', 'Disc']) {
        expect(_chip(tester, t).selected, isTrue, reason: t);
      }
      expect(find.text('Cinema One'), findsOneWidget);
    });

    test('the hint names each chip by its own label', () async {
      for (final locale in AppLocalizations.supportedLocales) {
        final l10n = await AppLocalizations.delegate.load(locale);
        final hint = l10n.radarrCalendarNoTypesMessage(
          releaseTypeText(l10n, ReleaseType.cinema),
          releaseTypeText(l10n, ReleaseType.digital),
          releaseTypeText(l10n, ReleaseType.physical),
        );
        for (final t in ReleaseType.values) {
          expect(hint, contains(releaseTypeText(l10n, t)), reason: '$locale');
        }
      }
    });

    testWidgets('the empty selection is accessible in every variant', (
      tester,
    ) async {
      final api = FakeRadarrApi()..calendarResult = Result.ok(_movies);
      await pumpMatrix(
        tester,
        (v) => radarrApp(
          v,
          api,
          const CalendarPage(padding: _pad),
          extra: [calendarTypesProvider.overrideWith(_NoTypes.new)],
        ),
        variants: [...phone, ...stress],
        verify: (v) => expectAccessible(tester),
      );
    });

    for (final (scale, gap) in [(1.0, 8.0), (2.0, 16.0)]) {
      testWidgets('the chips keep $gap dp under the top bar at text scale '
          '$scale', (tester) async {
        final api = FakeRadarrApi()..calendarResult = Result.ok(_movies);
        await pumpMatrix(
          tester,
          (v) => radarrApp(v, api, const CalendarPage(padding: _pad)),
          variants: harnessMatrix(
            sizes: const [Size(360, 800)],
            textScales: [scale],
            locales: const [Locale('en')],
            brightnesses: const [Brightness.dark],
          ),
        );
        final top = tester.getTopLeft(find.byType(FilterChip).first).dy;
        expect(top - _pad.top, gap);
      });

      testWidgets('offline, the gap at text scale $scale sits above the '
          'banner, not between it and the chips', (tester) async {
        final cache = MemoryPayloadCache();
        await cache.write(
          'srv1',
          'radarr.calendar',
          moviesJson(_movies),
          fixedNow.subtract(const Duration(minutes: 30)),
        );
        final api = FakeRadarrApi()
          ..calendarResult = const Result.err(
            AppError(ErrorCategory.networkUnreachable),
          );
        await pumpMatrix(
          tester,
          (v) => radarrApp(
            v,
            api,
            const CalendarPage(padding: _pad),
            cache: cache,
          ),
          variants: harnessMatrix(
            sizes: const [Size(360, 800)],
            textScales: [scale],
            locales: const [Locale('en')],
            brightnesses: const [Brightness.dark],
          ),
          verify: (v) => expectAccessible(tester),
        );
        final banner = find.byType(OfflineBanner);
        expect(banner, findsOneWidget);
        expect(tester.getTopLeft(banner).dy - _pad.top, gap);
        final chips = tester.getTopLeft(find.byType(FilterChip).first).dy;
        expect(chips - tester.getBottomLeft(banner).dy, ConsolarrSpacing.sm);
      });
    }
  });

  group('adding a movie', () {
    AddMovieRequest request() => AddMovieRequest(
      lookup: const RadarrMovie(
        id: 0,
        title: 'Example Movie',
        sortTitle: 'example movie',
        tmdbId: 99,
      ),
      qualityProfileId: 1,
      rootFolderPath: '/movies',
      minimumAvailability: MinimumAvailability.released,
      monitored: true,
    );

    test('reads a loaded calendar again', () async {
      final api = GatedApi()
        ..addResult = const Result.ok(
          RadarrMovie(
            id: 7,
            title: 'Example Movie',
            sortTitle: 'example movie',
            tmdbId: 99,
          ),
        );
      final (c, _) = switchingContainer(serverContext(api, 'srvA'));
      c.listen(calendarProvider, (_, _) {});
      await c.read(radarrContextProvider.future);
      await c.read(calendarProvider.future);
      final before = api.calendarCalls;
      expect(before, greaterThan(0));
      final error = await c.read(addMovieActionProvider)(request());
      expect(error, isNull);
      await settle();
      expect(api.calendarCalls, before + 1);
    });

    test('does not load a calendar nobody opened', () async {
      final api = GatedApi()
        ..addResult = const Result.ok(
          RadarrMovie(
            id: 7,
            title: 'Example Movie',
            sortTitle: 'example movie',
            tmdbId: 99,
          ),
        );
      final (c, _) = switchingContainer(serverContext(api, 'srvA'));
      await c.read(radarrContextProvider.future);
      await c.read(addMovieActionProvider)(request());
      await settle();
      expect(api.calendarCalls, 0);
    });
  });
}

/// No type picked, from the start.
class _NoTypes extends CalendarTypesNotifier {
  @override
  Set<ReleaseType> build() => const {};
}
