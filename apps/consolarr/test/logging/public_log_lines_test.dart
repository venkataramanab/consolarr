// SPDX-License-Identifier: GPL-3.0-or-later

// Public-host request lines (Enhanced metadata) use closed route words only,
// name the host by its closed code, and pass the strict diagnostics scrubber
// unchanged: no `/`, `.` or `:`, no title, no hash, no file name.

import 'package:consolarr/shared/logging/logging_interceptor.dart';
import 'package:consolarr/shared/logging/route_shape.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observability/observability.dart';
import 'package:test_harness/test_harness.dart';

const _scrubber = DiagnosticsScrubber();

class _Lines {
  final lines = <String>[];
  AppLogger get logger =>
      AppLogger(sink: (_, m) => lines.add(m), minLevel: LogLevel.debug);
}

/// Paths the public hosts serve, plus hostile ones.
final _paths = [
  '/t/p/w500/1E5baAaEse26fej7uHcjOgEE2t2.jpg',
  '/t/p/original/a_b-c.png',
  '/t/p/h632/x.webp',
  '/t/p/w92/Some_Secret_Title_Poster.jpg',
  '/banners/posters/12345-1.jpg',
  '/3/configuration',
  '/3/movie/603?language=en',
  '/t/p/w500/${'f' * 40}.jpg',
  '/x.y.z/a:b/user@host.test',
];

void main() {
  test('the TMDB API routes keep their words, ids become {id}', () {
    String j(List<String> parts) => parts.join(routeSeparator);
    expect(routeShape('/3/authentication'), j(['{id}', 'authentication']));
    expect(
      routeShape('/3/tv/1399/credits'),
      j(['{id}', 'tv', '{id}', 'credits']),
    );
    expect(
      routeShape('/3/tv/1399/videos'),
      j(['{id}', 'tv', '{id}', 'videos']),
    );
    expect(
      routeShape('/3/find/121361?external_source=tvdb_id'),
      j(['{id}', 'find', '{id}']),
    );
    // A title or an opaque id can never be a route word.
    expect(routeShape('/3/find/tt0944947'), j(['{id}', 'find', '{seg}']));
    expect(
      routeShape('/3/tv/Some-Show-Title/credits'),
      j(['{id}', 'tv', '{seg}', 'credits']),
    );
    expect(
      routeShape('/prefix/api/v3/credit', pathPrefix: '/prefix'),
      j(['api', 'v3', 'credit']),
    );
  });

  test('the public image shapes keep their words, files become {seg}', () {
    expect(
      routeShape('/t/p/w500/1E5baAaEse26fej7uHcjOgEE2t2.jpg'),
      ['t', 'p', 'w500', '{seg}'].join(routeSeparator),
    );
    expect(
      routeShape('/t/p/original/a_b-c.png'),
      ['t', 'p', 'original', '{seg}'].join(routeSeparator),
    );
    expect(
      routeShape('/t/p/h632/x.webp'),
      ['t', 'p', 'h632', '{seg}'].join(routeSeparator),
    );
    // Query strings never reach a shape.
    expect(routeShape('/t/p/w500/a.jpg?api_key=1'), isNot(contains('api_key')));
  });

  test('every public line, for every host, survives the scrubber', () async {
    final out = _Lines();
    for (final host in PublicHost.values) {
      for (final path in _paths) {
        for (final status in [200, 301, 404, 429, 500]) {
          final dio = Dio(BaseOptions(baseUrl: 'https://${host.host}'))
            ..httpClientAdapter = StubAdapter(
              (o) => ResponseBody.fromString('', status),
            )
            ..interceptors.add(
              LoggingInterceptor(out.logger, publicHost: host),
            );
          try {
            await dio.get<Object>(path);
          } on DioException {
            // Logged as a failure.
          }
        }
      }
      final interceptor = LoggingInterceptor(out.logger, publicHost: host);
      for (final path in _paths) {
        final uri = Uri.parse('https://${host.host}$path');
        interceptor
          ..artworkRejected(
            uri,
            status: 200,
            contentType: 'text/html',
            isEmpty: false,
          )
          ..artworkRejected(uri, status: 200, contentType: null, isEmpty: true)
          ..artworkMissing(uri, tried: 1);
      }
    }
    expect(out.lines, isNotEmpty);
    for (final line in out.lines) {
      expect(_scrubber.scrub(line), line, reason: line);
      for (final bad in ['/', '.', ':']) {
        expect(line, isNot(contains(bad)), reason: line);
      }
      for (final host in MetadataHosts.all) {
        expect(line, isNot(contains(host)), reason: line);
      }
    }
    final all = out.lines.join('\n');
    for (final leak in [
      'Secret',
      'Title',
      '1E5baAa',
      'a_b-c',
      '12345',
      'language',
      'user',
      'api_key',
    ]) {
      expect(all, isNot(contains(leak)), reason: leak);
    }
  });

  test('a public line says which host by its closed code', () async {
    final out = _Lines();
    final dio = Dio(BaseOptions(baseUrl: 'https://image.tmdb.org'))
      ..httpClientAdapter = StubAdapter((o) => ResponseBody.fromString('', 500))
      ..interceptors.add(
        LoggingInterceptor(out.logger, publicHost: PublicHost.tmdbImages),
      );
    try {
      await dio.get<Object>('/t/p/w500/a.jpg');
    } on DioException {
      // Logged.
    }
    expect(out.lines.single, startsWith('public tmdb_images GET '));
    expect(out.lines.single, contains('t·p·w500·{seg}'));
  });

  test(
    'a successful public image is not logged (images load in bulk)',
    () async {
      final out = _Lines();
      final dio = Dio(BaseOptions(baseUrl: 'https://image.tmdb.org'))
        ..httpClientAdapter = StubAdapter(
          (o) => ResponseBody.fromString('', 200),
        )
        ..interceptors.add(
          LoggingInterceptor(out.logger, publicHost: PublicHost.tmdbImages),
        );
      await dio.get<Object>('/t/p/w500/a.jpg');
      expect(out.lines, isEmpty);
    },
  );

  test('a server connection line is unchanged (no public tag)', () async {
    final out = _Lines();
    final dio = Dio(BaseOptions(baseUrl: 'https://radarr.example'))
      ..httpClientAdapter = StubAdapter((o) => ResponseBody.fromString('', 500))
      ..interceptors.add(LoggingInterceptor(out.logger));
    try {
      await dio.get<Object>('/api/v3/movie/7');
    } on DioException {
      // Logged.
    }
    expect(out.lines.single, startsWith('GET api·v3·movie·{id} failed'));
  });
}
