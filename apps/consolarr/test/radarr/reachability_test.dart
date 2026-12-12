// SPDX-License-Identifier: GPL-3.0-or-later

// checkReachable: a cheap status call that marks what a Radarr screen shows
// as offline as soon as the server cannot be reached, without waiting for
// the next refresh.

import 'dart:async';

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/radarr/application/radarr_providers.dart';
import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const _unreachable = AppError(ErrorCategory.networkUnreachable);

ProviderContainer _container(FakeRadarrApi api) {
  final c = ProviderContainer(overrides: radarrOverrides(api));
  addTearDown(c.dispose);
  return c;
}

RadarrData<List<RadarrMovie>> _data(ProviderContainer c) =>
    c.read(movieLibraryProvider).value! as RadarrData<List<RadarrMovie>>;

void main() {
  test('unreachable: the loaded library is marked offline at once, kept, '
      'and not fetched again', () async {
    final api = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(3)));
    final c = _container(api);
    await c.read(movieLibraryProvider.future);
    expect(_data(c).isOffline, isFalse);
    final fetches = api.moviesCalls;

    api.systemStatusResult = const Result.err(_unreachable);
    await c.read(movieLibraryProvider.notifier).checkReachable();

    expect(_data(c).isOffline, isTrue);
    expect(_data(c).snapshot.offlineError?.category, _unreachable.category);
    expect(_data(c).value, hasLength(3));
    expect(api.moviesCalls, fetches, reason: 'only the status call is made');
    expect(api.statusCalls, 1);
  });

  test(
    'reachable and current: nothing changes and nothing is fetched',
    () async {
      final api = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(2)));
      final c = _container(api);
      await c.read(movieLibraryProvider.future);
      final before = c.read(movieLibraryProvider).value;
      final fetches = api.moviesCalls;
      await c.read(movieLibraryProvider.notifier).checkReachable();
      expect(identical(c.read(movieLibraryProvider).value, before), isTrue);
      expect(api.moviesCalls, fetches);
    },
  );

  test('reachable again while marked offline: the library reloads', () async {
    final api = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(2)));
    final c = _container(api);
    await c.read(movieLibraryProvider.future);
    api.systemStatusResult = const Result.err(_unreachable);
    await c.read(movieLibraryProvider.notifier).checkReachable();
    expect(_data(c).isOffline, isTrue);

    api.systemStatusResult = const Result.ok(ArrSystemStatus(version: '5.0'));
    api.moviesResult = Result.ok(fakeMovies(4));
    await c.read(movieLibraryProvider.notifier).checkReachable();
    expect(_data(c).isOffline, isFalse);
    expect(_data(c).value, hasLength(4));
  });

  test('a failure that may not fall back (auth) reloads, so it shows as '
      'such instead of behind old data', () async {
    final api = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(2)));
    final c = _container(api);
    await c.read(movieLibraryProvider.future);
    api
      ..systemStatusResult = const Result.err(
        AppError(ErrorCategory.authFailed),
      )
      ..moviesResult = const Result.err(AppError(ErrorCategory.authFailed));
    await c.read(movieLibraryProvider.notifier).checkReachable();
    expect(c.read(movieLibraryProvider).value, isA<RadarrFailure>());
  });

  test('a second call while a check runs waits for that check, and makes '
      'no second status call', () async {
    final api = _HeldStatusApi(fakeMovies(2));
    final c = _container(api);
    await c.read(movieLibraryProvider.future);
    final notifier = c.read(movieLibraryProvider.notifier);
    final first = notifier.checkReachable();
    var secondDone = false;
    final second = notifier.checkReachable().then((_) => secondDone = true);
    await Future<void>.delayed(Duration.zero);
    expect(secondDone, isFalse, reason: 'the answer is not known yet');
    api.status.complete(const Result.err(_unreachable));
    await Future.wait([first, second]);
    expect(_data(c).isOffline, isTrue);
    expect(api.heldCalls, 1);
  });

  test('before the library has loaded it does nothing', () async {
    final api = FakeRadarrApi(moviesResult: Result.ok(fakeMovies(2)));
    final c = _container(api);
    await c.read(movieLibraryProvider.notifier).checkReachable();
    expect(api.statusCalls, 0);
  });

  test('a reload during the check drops its answer', () async {
    final api = _HeldStatusApi(fakeMovies(2));
    final c = _container(api);
    final sub = c.listen(movieLibraryProvider, (_, _) {});
    addTearDown(sub.close);
    await c.read(movieLibraryProvider.future);
    final check = c.read(movieLibraryProvider.notifier).checkReachable();
    // A reload (server switch, invalidation) starts a new generation.
    c.invalidate(movieLibraryProvider);
    await c.read(movieLibraryProvider.future);
    api.status.complete(const Result.err(_unreachable));
    await check;
    expect(_data(c).isOffline, isFalse);
  });
}

/// Holds the status answer until the test releases it.
class _HeldStatusApi extends FakeRadarrApi {
  _HeldStatusApi(List<RadarrMovie> movies)
    : super(moviesResult: Result.ok(movies));
  final status = Completer<Result<ArrSystemStatus>>();
  int heldCalls = 0;
  @override
  Future<Result<ArrSystemStatus>> systemStatus() {
    heldCalls++;
    return status.future;
  }
}
