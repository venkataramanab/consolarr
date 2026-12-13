// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/radarr/data/radarr_repository.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  late FakeRadarrApi api;
  late MemoryPayloadCache cache;
  late RadarrRepository repo;
  setUp(() {
    api = FakeRadarrApi();
    cache = MemoryPayloadCache();
    repo = RadarrRepository(
      api: api,
      cache: cache,
      serverId: 'srv1',
      clock: () => fixedNow,
    );
  });

  test('a live load is stored and returned fresh', () async {
    api.moviesResult = Result.ok(fakeMovies(3));
    final r = await repo.library();
    expect(r.valueOrNull!.value, hasLength(3));
    expect(r.valueOrNull!.isOffline, isFalse);
    expect(cache.rows, isNotEmpty);
  });

  test('reachability failures fall back to the cache with the error', () async {
    api.moviesResult = Result.ok(fakeMovies(2));
    await repo.library();
    for (final c in [
      ErrorCategory.networkUnreachable,
      ErrorCategory.timeout,
      ErrorCategory.serverError,
    ]) {
      api.moviesResult = Result.err(AppError(c));
      final r = await repo.library();
      expect(r.valueOrNull!.isOffline, isTrue, reason: c.code);
      expect(r.valueOrNull!.value, hasLength(2));
    }
  });

  test('auth, version and TLS failures never fall back to the cache', () async {
    api.moviesResult = Result.ok(fakeMovies(2));
    await repo.library();
    for (final c in [
      ErrorCategory.authFailed,
      ErrorCategory.unsupportedVersion,
      ErrorCategory.tlsUntrusted,
      ErrorCategory.tlsPinMismatch,
      ErrorCategory.tlsExpired,
    ]) {
      api.moviesResult = Result.err(AppError(c));
      final r = await repo.library();
      expect(r.errorOrNull?.category, c);
    }
  });

  test('nothing is written to the cache on failure', () async {
    api.moviesResult = const Result.err(AppError(ErrorCategory.authFailed));
    await repo.library();
    expect(cache.rows, isEmpty);
  });

  test('offline detail falls back to its library row', () async {
    api.moviesResult = Result.ok(fakeMovies(3));
    await repo.library();
    api.movieResult = const Result.err(AppError(ErrorCategory.timeout));
    final r = await repo.movie(2);
    expect(r.valueOrNull!.isOffline, isTrue);
    expect(r.valueOrNull!.value.id, 2);
  });

  test('a deleted movie is not_found and never comes back from the cache', () async {
    api.moviesResult = Result.ok(fakeMovies(3));
    await repo.library();
    api.movieResult = Result.ok(fakeMovie(2));
    await repo.movie(2);
    expect(cache.rows.keys, contains('srv1|${RadarrRepository.movieKey(2)}'));

    api.movieResult = const Result.err(AppError(ErrorCategory.notFound));
    final gone = await repo.movie(2);
    expect(gone.errorOrNull?.category, ErrorCategory.notFound);

    // Offline later: neither its own cache entry nor its library row serve it.
    api.movieResult = const Result.err(AppError(ErrorCategory.timeout));
    final offline = await repo.movie(2);
    expect(offline.isErr, isTrue);
    expect(offline.errorOrNull?.category, ErrorCategory.timeout);

    // The rest of the cached library is intact.
    api.moviesResult = const Result.err(AppError(ErrorCategory.timeout));
    final lib = await repo.library();
    expect([for (final m in lib.valueOrNull!.value) m.id], [1, 3]);
    expect(lib.valueOrNull!.isOffline, isTrue);
  });

  group('deleteMovie', () {
    Future<void> seed() async {
      api.moviesResult = Result.ok(fakeMovies(3));
      await repo.library();
      api.movieResult = Result.ok(fakeMovie(2));
      await repo.movie(2);
      api.calendarResult = Result.ok([fakeMovie(2), fakeMovie(3)]);
      await repo.calendar(fixedNow, fixedNow);
    }

    Future<void> expectForgotten() async {
      for (final c in [
        ErrorCategory.timeout,
        ErrorCategory.networkUnreachable,
      ]) {
        api
          ..movieResult = Result.err(AppError(c))
          ..moviesResult = Result.err(AppError(c))
          ..calendarResult = Result.err(AppError(c));
        expect((await repo.movie(2)).isErr, isTrue, reason: c.code);
        final lib = await repo.library();
        expect([for (final m in lib.valueOrNull!.value) m.id], [1, 3]);
        final cal = await repo.calendar(fixedNow, fixedNow);
        expect([for (final m in cal.valueOrNull!.value) m.id], [3]);
      }
    }

    test('passes both choices through and forgets the cached copies', () async {
      await seed();
      final r = await repo.deleteMovie(
        2,
        deleteFiles: true,
        addImportExclusion: false,
      );
      expect(r.isOk, isTrue);
      expect(api.calls.last, 'delete 2 files=true exclusion=false');
      await expectForgotten();
    });

    test('a movie already gone counts as deleted', () async {
      await seed();
      api.deleteResult = const Result.err(AppError(ErrorCategory.notFound));
      final r = await repo.deleteMovie(
        2,
        deleteFiles: false,
        addImportExclusion: true,
      );
      expect(r.isOk, isTrue);
      await expectForgotten();
    });

    test('a failure keeps every cached copy and returns the error', () async {
      await seed();
      for (final c in [
        ErrorCategory.timeout,
        ErrorCategory.networkUnreachable,
        ErrorCategory.serverError,
        ErrorCategory.authFailed,
        // A redirected DELETE is refused, never followed as a GET.
        ErrorCategory.redirectRefused,
      ]) {
        api.deleteResult = Result.err(AppError(c));
        final r = await repo.deleteMovie(
          2,
          deleteFiles: false,
          addImportExclusion: false,
        );
        expect(r.errorOrNull?.category, c);
      }
      api
        ..movieResult = const Result.err(AppError(ErrorCategory.timeout))
        ..moviesResult = const Result.err(AppError(ErrorCategory.timeout));
      expect((await repo.movie(2)).valueOrNull?.value.id, 2);
      final lib = await repo.library();
      expect(lib.valueOrNull!.value, hasLength(3));
    });
  });

  test('a movie that was never cached is not_found', () async {
    api.movieResult = const Result.err(AppError(ErrorCategory.notFound));
    final missing = await repo.movie(77);
    expect(missing.errorOrNull?.category, ErrorCategory.notFound);
  });

  test('a damaged cache entry is skipped, not fatal', () async {
    await cache.write(
      'srv1',
      RadarrRepository.libraryKey,
      '[{"id":1,"title":"Example Movie"},{"id":"x"}, 5]',
      fixedNow,
    );
    api.moviesResult = const Result.err(AppError(ErrorCategory.timeout));
    final r = await repo.library();
    expect(r.valueOrNull!.value, hasLength(1));
  });
}
