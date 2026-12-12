// SPDX-License-Identifier: GPL-3.0-or-later

// F19: Missing with Radarr unreachable. Cached data shows with the offline
// banner; with no cache the error shows; the "nothing is missing" text only
// ever describes a library that loaded from the server.

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/radarr/application/radarr_providers.dart';
import 'package:consolarr/features/radarr/domain/wanted.dart';
import 'package:consolarr/features/radarr/presentation/missing_page.dart';
import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'harness.dart';
import 'support.dart';

const _pad = EdgeInsets.fromLTRB(16, 60, 16, 88);
const _unreachable = Result<List<RadarrMovie>>.err(
  AppError(ErrorCategory.networkUnreachable),
);
const _successHeadline = 'Nothing is missing';
const _successMessage = 'Every monitored movie in this list has a file.';

bool _en(HarnessVariant v) => v.locale == const Locale('en');
final _both = [...phone, ...stress];

// fixedNow is 2026-05-01 12:00Z.
final _withMissing = [
  fakeMovie(
    1,
    title: 'Released Missing',
    hasFile: false,
    digital: DateTime.utc(2026, 3, 1),
  ),
  fakeMovie(2, title: 'Has File', digital: DateTime.utc(2026, 2, 1)),
];

Future<MemoryPayloadCache> _cacheOf(List<RadarrMovie> movies) async {
  final cache = MemoryPayloadCache();
  await cache.write(
    'srv1',
    'radarr.movies',
    moviesJson(movies),
    fixedNow.subtract(const Duration(hours: 1)),
  );
  return cache;
}

ProviderContainer _container(FakeRadarrApi api, {MemoryPayloadCache? cache}) {
  final c = ProviderContainer(overrides: radarrOverrides(api, cache: cache));
  addTearDown(c.dispose);
  return c;
}

void main() {
  group('wantedMoviesProvider', () {
    test('offline with a cached library: the cached wanted rows', () async {
      final api = FakeRadarrApi(moviesResult: _unreachable);
      final c = _container(api, cache: await _cacheOf(_withMissing));
      final lib = await c.read(movieLibraryProvider.future);
      expect((lib as RadarrData<List<RadarrMovie>>).isOffline, isTrue);
      final rows = c.read(wantedMoviesProvider(WantedScope.released));
      expect(rows?.map((m) => m.title), ['Released Missing']);
    });

    test(
      'offline with no cache: null (unknown), never an empty list',
      () async {
        final api = FakeRadarrApi(moviesResult: _unreachable);
        final c = _container(api);
        expect(await c.read(movieLibraryProvider.future), isA<RadarrFailure>());
        for (final scope in WantedScope.values) {
          expect(c.read(wantedMoviesProvider(scope)), isNull, reason: '$scope');
        }
      },
    );

    test('while the library loads: null, not an empty list', () {
      final api = FakeRadarrApi(moviesResult: Result.ok(_withMissing));
      final c = _container(api);
      expect(c.read(wantedMoviesProvider(WantedScope.released)), isNull);
    });

    test('online and nothing wanted: an empty list', () async {
      final api = FakeRadarrApi(moviesResult: Result.ok([fakeMovie(1)]));
      final c = _container(api);
      await c.read(movieLibraryProvider.future);
      expect(c.read(wantedMoviesProvider(WantedScope.released)), isEmpty);
    });
  });

  group('MissingPage', () {
    testWidgets('online and nothing missing: the empty state, no banner', (
      tester,
    ) async {
      final api = FakeRadarrApi(moviesResult: Result.ok([fakeMovie(1)]));
      await pumpMatrix(
        tester,
        (v) => radarrApp(v, api, const MissingPage(padding: _pad)),
        variants: _both,
        verify: (v) async {
          if (_en(v)) {
            expect(find.text(_successHeadline), findsOneWidget);
            expect(find.text(_successMessage), findsOneWidget);
            expect(find.textContaining('Updated'), findsNothing);
          }
          await expectAccessible(tester);
        },
      );
    });

    testWidgets('offline with cache: cached rows under the offline banner '
        'with Retry', (tester) async {
      final cache = await _cacheOf(_withMissing);
      final api = FakeRadarrApi(moviesResult: _unreachable);
      await pumpMatrix(
        tester,
        (v) =>
            radarrApp(v, api, const MissingPage(padding: _pad), cache: cache),
        variants: _both,
        verify: (v) async {
          if (_en(v)) {
            expect(find.text('Released Missing'), findsOneWidget);
            expect(find.textContaining('Updated 1 hour ago'), findsOneWidget);
            expect(find.text('Try again'), findsOneWidget);
            expect(find.text(_successHeadline), findsNothing);
          }
          await expectAccessible(tester);
        },
      );
      // Retry reaches the server again.
      await pumpMatrix(
        tester,
        (v) =>
            radarrApp(v, api, const MissingPage(padding: _pad), cache: cache),
        variants: phone,
      );
      final before = api.moviesCalls;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(api.moviesCalls, before + 1);
    });

    testWidgets('offline with a cache that has nothing missing: the banner '
        'and the saved-copy text, never the success text', (tester) async {
      final cache = await _cacheOf([fakeMovie(2, title: 'Has File')]);
      final api = FakeRadarrApi(moviesResult: _unreachable);
      await pumpMatrix(
        tester,
        (v) =>
            radarrApp(v, api, const MissingPage(padding: _pad), cache: cache),
        variants: _both,
        verify: (v) async {
          if (_en(v)) {
            expect(find.textContaining('Updated 1 hour ago'), findsOneWidget);
            expect(find.text('Try again'), findsOneWidget);
            expect(find.text(_successHeadline), findsNothing);
            expect(find.text(_successMessage), findsNothing);
            expect(find.text('No movies in the saved copy'), findsOne);
          }
          await expectAccessible(tester);
        },
      );
    });

    testWidgets('offline without cache: the error view with Retry, never the '
        'success text', (tester) async {
      final api = FakeRadarrApi(moviesResult: _unreachable);
      await pumpMatrix(
        tester,
        (v) => radarrApp(v, api, const MissingPage(padding: _pad)),
        variants: _both,
        verify: (v) async {
          if (_en(v)) {
            expect(find.text(_successHeadline), findsNothing);
            expect(find.text(_successMessage), findsNothing);
            expect(find.text('Try again'), findsOneWidget);
          }
          await expectAccessible(tester);
        },
      );
    });
  });
}
