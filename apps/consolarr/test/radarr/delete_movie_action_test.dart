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
        serverId: 'srv1',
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
      serverId: 'srv1',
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
        serverId: 'srv1',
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
      serverId: 'srv1',
      deleteFiles: false,
      addImportExclusion: false,
    );
    expect(error, isNotNull);
    expect(api.calls, isEmpty);
  });

  for (final (label, thrown, expected) in [
    (
      'an app error',
      const AppError(
        ErrorCategory.authFailed,
        debugDetail: 'needs_credentials',
      ),
      ErrorCategory.authFailed,
    ),
    ('any other error', StateError('lookup'), ErrorCategory.parseError),
  ]) {
    test('the server lookup fails with $label: returned as an error, never '
        'thrown, and no request', () async {
      final api = FakeRadarrApi();
      final c = ProviderContainer(
        overrides: radarrOverrides(
          api,
          includeContext: false,
        )..add(radarrContextProvider.overrideWith((ref) async => throw thrown)),
      );
      addTearDown(c.dispose);
      final error = await c.read(deleteMovieActionProvider)(
        2,
        serverId: 'srv1',
        deleteFiles: false,
        addImportExclusion: false,
      );
      expect(error?.category, expected);
      expect(api.calls, isEmpty);
    });
  }

  test('a server switch while deleting leaves the new server alone', () async {
    final a = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)))
      ..deleteGate = Completer<void>();
    final b = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(5)));
    final (c, holder) = switchingContainer(serverContext(a, 'srvA'));
    c.listen(movieLibraryProvider, (_, _) {});
    await c.read(movieLibraryProvider.future);

    final pending = c.read(deleteMovieActionProvider)(
      2,
      serverId: 'srvA',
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

  test(
    'confirmed after a switch: refused, nothing sent to either server',
    () async {
      final a = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)));
      final b = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(5)));
      final (c, holder) = switchingContainer(serverContext(a, 'srvA'));
      c.listen(movieLibraryProvider, (_, _) {});
      await c.read(movieLibraryProvider.future);
      // The dialog was opened for srvA's movie 2; srvB became active.
      c.read(holder.notifier).activate(serverContext(b, 'srvB'));
      await c.read(movieLibraryProvider.future);
      await settle();
      final bLoads = b.moviesCalls;

      final error = await c.read(deleteMovieActionProvider)(
        2,
        serverId: 'srvA',
        deleteFiles: true,
        addImportExclusion: false,
      );
      expect(error, isA<RadarrServerSwitchedError>());
      expect(b.calls, isEmpty, reason: 'srvB movie 2 is another movie');
      expect(a.calls, isEmpty, reason: 'srvA is no longer active');
      await settle();
      expect(ids(c), [1, 2, 3, 4, 5]);
      expect(b.moviesCalls, bLoads, reason: 'nothing reloads');
    },
  );

  test('switched away and back: the delete goes to that server', () async {
    final a = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)));
    final b = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(5)));
    final (c, holder) = switchingContainer(serverContext(a, 'srvA'));
    c.listen(movieLibraryProvider, (_, _) {});
    await c.read(movieLibraryProvider.future);
    c.read(holder.notifier).activate(serverContext(b, 'srvB'));
    await settle();
    c.read(holder.notifier).activate(serverContext(a, 'srvA'));
    await c.read(movieLibraryProvider.future);

    final error = await c.read(deleteMovieActionProvider)(
      2,
      serverId: 'srvA',
      deleteFiles: false,
      addImportExclusion: false,
    );
    expect(error, isNull);
    expect(a.calls, ['delete 2 files=false exclusion=false']);
    expect(b.calls, isEmpty);
  });

  test('the detail notifier names the server its movie came from', () async {
    final a = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)));
    final b = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)));
    final (c, holder) = switchingContainer(serverContext(a, 'srvA'));
    c.listen(movieDetailProvider(2), (_, _) {});
    await c.read(movieDetailProvider(2).future);
    expect(c.read(movieDetailProvider(2).notifier).serverId, 'srvA');
    c.read(holder.notifier).activate(serverContext(b, 'srvB'));
    await c.read(movieDetailProvider(2).future);
    expect(c.read(movieDetailProvider(2).notifier).serverId, 'srvB');
  });

  test('after a delete an open detail shows the movie gone at once, with no '
      'reload (a lagging server still answering it changes nothing)', () async {
    final api = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)));
    final c = await loaded(api);
    c.listen(movieDetailProvider(2), (_, _) {});
    expect(
      await c.read(movieDetailProvider(2).future),
      isA<RadarrData<RadarrMovie>>(),
    );
    final before = api.movieCalls;
    final error = await c.read(deleteMovieActionProvider)(
      2,
      serverId: 'srv1',
      deleteFiles: false,
      addImportExclusion: false,
    );
    expect(error, isNull);
    final now = c.read(movieDetailProvider(2));
    expect(now.isLoading, isFalse, reason: 'no reload');
    expect(now.value, isA<RadarrGone<RadarrMovie>>());
    await settle();
    expect(api.movieCalls, before, reason: 'nothing asked again');
    expect(
      c.read(movieDetailProvider(2)).value,
      isA<RadarrGone<RadarrMovie>>(),
    );
  });

  test('the action is torn down while the server is still being looked up: '
      'no delete is sent', () async {
    final api = FakeRadarrApi();
    final gate = Completer<void>();
    final c = ProviderContainer(
      overrides: radarrOverrides(api, includeContext: false)
        ..add(
          radarrContextProvider.overrideWith((ref) async {
            await gate.future;
            return serverContext(api, 'srv1');
          }),
        ),
    );
    addTearDown(c.dispose);
    final pending = c.read(deleteMovieActionProvider)(
      2,
      serverId: 'srv1',
      deleteFiles: true,
      addImportExclusion: false,
    );
    // Rebuilt: the running action's ref is no longer mounted.
    c
      ..invalidate(deleteMovieActionProvider)
      ..read(deleteMovieActionProvider);
    await settle();
    gate.complete();
    expect(await pending, isNotNull, reason: 'not reported as deleted');
    expect(api.calls, isEmpty);
  });

  test(
    'after a delete the movie detail reloads: it shows the movie gone',
    () async {
      final api = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)));
      final c = await loaded(api);
      c.listen(movieDetailProvider(2), (_, _) {});
      final shown = await c.read(movieDetailProvider(2).future);
      expect(shown, isA<RadarrData<RadarrMovie>>());
      api.movieResult = const Result.err(AppError(ErrorCategory.notFound));
      final error = await c.read(deleteMovieActionProvider)(
        2,
        serverId: 'srv1',
        deleteFiles: false,
        addImportExclusion: false,
      );
      expect(error, isNull);
      await settle();
      expect(
        await c.read(movieDetailProvider(2).future),
        isA<RadarrGone<RadarrMovie>>(),
        reason: 'no stale detail of a deleted movie',
      );
    },
  );

  test(
    'answered while a switch is still loading: nothing shown is touched',
    () async {
      final a = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)))
        ..deleteGate = Completer<void>();
      final b = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(5)));
      final contextGate = Completer<void>();
      final (c, holder) = switchingContainer(
        serverContext(a, 'srvA'),
        // srvB takes a while to connect.
        connecting: (next) async {
          if (next?.serverId == 'srvB') await contextGate.future;
        },
      );
      c.listen(movieLibraryProvider, (_, _) {});
      await c.read(movieLibraryProvider.future);
      final pending = c.read(deleteMovieActionProvider)(
        2,
        serverId: 'srvA',
        deleteFiles: false,
        addImportExclusion: false,
      );
      await settle();
      c.read(holder.notifier).activate(serverContext(b, 'srvB'));
      await settle();
      expect(c.read(radarrContextProvider).isLoading, isTrue);
      final aLoads = a.moviesCalls;
      a.deleteGate!.complete();
      expect(await pending, isNull);
      await settle();
      expect(
        c.read(movieLibraryProvider).isLoading,
        isTrue,
        reason: 'mid-switch the library is not handed back srvA\'s list',
      );
      contextGate.complete();
      await c.read(movieLibraryProvider.future);
      await settle();
      expect(ids(c), [1, 2, 3, 4, 5], reason: 'srvB list, not srvA minus 2');
      expect(
        a.moviesCalls,
        aLoads,
        reason: 'no reload of srvA after the switch',
      );
      expect(b.calls, isEmpty);
    },
  );
}
