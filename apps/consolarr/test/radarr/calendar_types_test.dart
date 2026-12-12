// SPDX-License-Identifier: GPL-3.0-or-later

// F10: the type chips narrow the calendar to the types picked; none picked
// shows every type, and "Show all" goes back to that. Adding a movie reads a
// calendar already loaded again.

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/radarr/application/radarr_providers.dart';
import 'package:consolarr/features/radarr/presentation/calendar_page.dart';
import 'package:core/core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
    test('none picked at first; picking narrows, unpicking empties', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final n = c.read(calendarTypesProvider.notifier);
      expect(c.read(calendarTypesProvider), isEmpty);
      n.toggle(ReleaseType.cinema);
      expect(c.read(calendarTypesProvider), {ReleaseType.cinema});
      n.toggle(ReleaseType.digital);
      expect(c.read(calendarTypesProvider), {
        ReleaseType.cinema,
        ReleaseType.digital,
      });
      n.toggle(ReleaseType.cinema);
      n.toggle(ReleaseType.digital);
      // Empty is allowed: it shows every type.
      expect(c.read(calendarTypesProvider), isEmpty);
      n
        ..toggle(ReleaseType.physical)
        ..showAll();
      expect(c.read(calendarTypesProvider), isEmpty);
    });

    test('no type picked lists every type', () {
      final m = fakeMovie(
        1,
        inCinemas: DateTime.utc(2026, 5, 2),
        digital: DateTime.utc(2026, 5, 1),
        physical: DateTime.utc(2026, 5, 3),
      );
      expect(
        [
          for (final e in calendarEntries([m], const {})) e.type,
        ],
        [ReleaseType.digital, ReleaseType.cinema, ReleaseType.physical],
      );
    });
  });

  group('calendar chips', () {
    testWidgets('open on "Show all" with every type listed', (tester) async {
      final api = FakeRadarrApi()..calendarResult = Result.ok(_movies);
      await pumpMatrix(
        tester,
        (v) => radarrApp(v, api, const CalendarPage(padding: _pad)),
        variants: [...phone, ...stress],
        verify: (v) => expectAccessible(tester),
      );
      await pumpMatrix(
        tester,
        (v) => radarrApp(v, api, const CalendarPage(padding: _pad)),
        variants: phone,
      );
      expect(_chip(tester, 'Show all').selected, isTrue);
      for (final t in ['Cinema', 'Digital', 'Disc']) {
        expect(_chip(tester, t).selected, isFalse, reason: t);
      }
      expect(find.text('Cinema One'), findsOneWidget);
      expect(find.text('Digital Two'), findsOneWidget);
      expect(find.text('Disc Three'), findsOneWidget);
    });

    testWidgets('tapping Cinema shows only cinema releases', (tester) async {
      final api = FakeRadarrApi()..calendarResult = Result.ok(_movies);
      await pumpMatrix(
        tester,
        (v) => radarrApp(v, api, const CalendarPage(padding: _pad)),
        variants: phone,
      );
      await _tapChip(tester, 'Cinema');
      expect(_chip(tester, 'Cinema').selected, isTrue);
      expect(_chip(tester, 'Show all').selected, isFalse);
      expect(find.text('Cinema One'), findsOneWidget);
      expect(find.text('Digital Two'), findsNothing);
      expect(find.text('Disc Three'), findsNothing);
      await expectAccessible(tester);

      // A second type adds to the first.
      await _tapChip(tester, 'Digital');
      expect(find.text('Cinema One'), findsOneWidget);
      expect(find.text('Digital Two'), findsOneWidget);
      expect(find.text('Disc Three'), findsNothing);
    });

    testWidgets('"Show all" and unpicking the last type list everything', (
      tester,
    ) async {
      final api = FakeRadarrApi()..calendarResult = Result.ok(_movies);
      await pumpMatrix(
        tester,
        (v) => radarrApp(v, api, const CalendarPage(padding: _pad)),
        variants: phone,
      );
      await _tapChip(tester, 'Disc');
      expect(find.text('Cinema One'), findsNothing);
      await _tapChip(tester, 'Show all');
      expect(_chip(tester, 'Show all').selected, isTrue);
      expect(_chip(tester, 'Disc').selected, isFalse);
      expect(find.text('Cinema One'), findsOneWidget);
      expect(find.text('Disc Three'), findsOneWidget);

      await _tapChip(tester, 'Digital');
      expect(find.text('Cinema One'), findsNothing);
      await _tapChip(tester, 'Digital');
      expect(_chip(tester, 'Show all').selected, isTrue);
      expect(find.text('Cinema One'), findsOneWidget);
      expect(find.text('Digital Two'), findsOneWidget);
    });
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
