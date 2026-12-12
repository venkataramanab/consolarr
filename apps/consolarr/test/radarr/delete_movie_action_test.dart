// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/radarr/application/radarr_providers.dart';
import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';
import 'switching.dart';

/// PR 6b: deleting a movie from the detail screen. The action outlives the
/// screen (it pops on success), so it runs on the provider's own `ref`.
void main() {
  List<int> ids(ProviderContainer c) {
    final s = c.read(movieLibraryProvider).value;
    return s is RadarrData<List<RadarrMovie>>
        ? [for (final m in s.value) m.id]
        : const [];
  }

  Future<ProviderContainer> loaded(FakeRadarrApi api) async {
    final c = ProviderContainer(overrides: radarrOverrides(api));
    addTearDown(c.dispose);
    c
      ..listen(movieLibraryProvider, (_, _) {})
      ..listen(calendarProvider, (_, _) {});
    await c.read(movieLibraryProvider.future);
    await c.read(calendarProvider.future);
    return c;
  }

  test(
    'passes the choices, drops the row, reloads library and calendar',
    () async {
      final api = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)))
        ..calendarResult = Result.ok([fakeMovie(2)]);
      final c = await loaded(api);
      final libraryLoads = api.moviesCalls;
      final calendarLoads = api.calendarCalls;

      // The server no longer has it once the delete succeeds.
      api
        ..moviesResult = Result.ok([fakeMovie(1), fakeMovie(3)])
        ..calendarResult = const Result.ok([]);
      final pending = c.read(deleteMovieActionProvider)(
        2,
        deleteFiles: true,
        addImportExclusion: true,
      );
      final error = await pending;
      expect(error, isNull);
      expect(api.calls, ['delete 2 files=true exclusion=true']);
      expect(ids(c), [1, 3], reason: 'gone from the list at once');
      await settle();
      expect(api.moviesCalls, greaterThan(libraryLoads));
      expect(api.calendarCalls, greaterThan(calendarLoads));
      expect(ids(c), [1, 3]);
    },
  );

  test('unticked choices are sent as false', () async {
    final api = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(2)));
    final c = await loaded(api);
    await c.read(deleteMovieActionProvider)(
      1,
      deleteFiles: false,
      addImportExclusion: false,
    );
    expect(api.calls, ['delete 1 files=false exclusion=false']);
  });

  for (final category in [
    ErrorCategory.timeout,
    ErrorCategory.networkUnreachable,
    ErrorCategory.serverError,
    ErrorCategory.authFailed,
  ]) {
    test('a ${category.code} failure is returned; nothing changes', () async {
      final api = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)))
        ..deleteResult = Result.err(AppError(category));
      final c = await loaded(api);
      final libraryLoads = api.moviesCalls;
      final error = await c.read(deleteMovieActionProvider)(
        2,
        deleteFiles: false,
        addImportExclusion: false,
      );
      expect(error?.category, category);
      await settle();
      expect(ids(c), [1, 2, 3]);
      expect(api.moviesCalls, libraryLoads, reason: 'no reload');
    });
  }

  test('no active server: an error, no request', () async {
    final api = FakeRadarrApi();
    final c = ProviderContainer(
      overrides: radarrOverrides(api, includeContext: false)
        ..add(radarrContextProvider.overrideWith((ref) async => null)),
    );
    addTearDown(c.dispose);
    final error = await c.read(deleteMovieActionProvider)(
      2,
      deleteFiles: false,
      addImportExclusion: false,
    );
    expect(error, isNotNull);
    expect(api.calls, isEmpty);
  });

  test('a server switch while deleting leaves the new server alone', () async {
    final a = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)))
      ..deleteGate = Completer<void>();
    final b = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(5)));
    final (c, holder) = switchingContainer(serverContext(a, 'srvA'));
    c.listen(movieLibraryProvider, (_, _) {});
    await c.read(movieLibraryProvider.future);

    final pending = c.read(deleteMovieActionProvider)(
      2,
      deleteFiles: false,
      addImportExclusion: false,
    );
    await settle();
    c.read(holder.notifier).activate(serverContext(b, 'srvB'));
    await c.read(movieLibraryProvider.future);
    await settle();
    final bLoads = b.moviesCalls;
    a.deleteGate!.complete();
    expect(await pending, isNull, reason: 'the delete itself succeeded');
    await settle();
    expect(ids(c), [1, 2, 3, 4, 5], reason: 'movie 2 of srvB is untouched');
    expect(b.moviesCalls, bLoads);
    expect(b.calls, isEmpty);
  });
}
