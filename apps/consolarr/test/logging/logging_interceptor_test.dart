// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:consolarr/shared/logging/logging_interceptor.dart';
import 'package:consolarr/shared/logging/route_shape.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observability/observability.dart';
import 'package:test_harness/test_harness.dart';

// Canaries: none of these may ever reach a log line.
const _host = 'canary-host.invalid';
const _key = 'test-key-CANARY0000';
const _user = 'canaryuser';
const _pass = 'canarypass';
const _title = 'Canary Movie Title';
// Built at run time: a literal token-shaped string would be flagged by the
// secret scanner.
final _basic = base64.encode(utf8.encode('$_user:$_pass'));

/// An adapter whose request never finishes on its own: it completes [started]
/// once the request is in flight and ends only when the caller cancels, the
/// way a real adapter does.
class _HangingAdapter implements HttpClientAdapter {
  _HangingAdapter(this.started);

  final Completer<void> started;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    started.complete();
    await cancelFuture;
    throw DioException.requestCancelled(
      requestOptions: options,
      reason: 'cancelled',
    );
  }

  @override
  void close({bool force = false}) {}
}

class _Lines {
  final List<(LogLevel, String)> lines = [];
  AppLogger logger({LogLevel min = LogLevel.debug}) =>
      AppLogger(sink: (l, m) => lines.add((l, m)), minLevel: min);
  String get all => lines.map((l) => l.$2).join('\n');
}

Dio _dio(
  _Lines out,
  HttpClientAdapter adapter, {
  String prefix = '',
  LogLevel min = LogLevel.debug,
}) {
  final dio = Dio(
    BaseOptions(
      baseUrl: 'https://$_host:7878$prefix',
      headers: {'X-Api-Key': _key, 'Authorization': 'Basic $_basic'},
    ),
  )..httpClientAdapter = adapter;
  dio.interceptors.add(
    LoggingInterceptor(out.logger(min: min), pathPrefix: prefix),
  );
  return dio;
}

ResponseBody _json(String body, [int status = 200]) => ResponseBody.fromString(
  body,
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

void main() {
  group('routeShape', () {
    test('joins known route words with a middle dot, ids become {id}', () {
      expect(routeShape('/api/v3/movie/123'), 'api·v3·movie·{id}');
      expect(routeShape('/api/v3/movie'), 'api·v3·movie');
      expect(routeShape('api/v3/queue/status'), 'api·v3·queue·status');
      expect(routeShape('/api/v3/system/status'), 'api·v3·system·status');
      expect(routeShape('/api/v2/torrents/info'), 'api·v2·torrents·info');
      expect(routeShape('/transmission/rpc'), 'transmission·rpc');
      expect(routeShape('/json'), 'json');
      expect(routeShape('/'), '{root}');
      expect(
        routeShape('/api/v2/torrents/${'a' * 40}'),
        'api·v2·torrents·{seg}',
      );
      expect(
        routeShape(
          '/radarr/api/v3/mediacover/12/poster-500.jpg?h=x',
          pathPrefix: '/radarr',
        ),
        'api·v3·mediacover·{id}·poster-500_jpg',
      );
      expect(
        routeShape('/MediaCover/12/poster-500.jpg'),
        'MediaCover·{id}·poster-500_jpg',
      );
      expect(
        routeShape('/MediaCoverProxy/${'b' * 64}/${'c' * 32}.jpg'),
        'MediaCoverProxy·{seg}·{seg}',
      );
    });

    test('a title or slug can never reach the output (closed vocabulary)', () {
      expect(routeShape('/x/Canary%20Movie'), '{seg}·{seg}');
      expect(routeShape('/x/canary-movie-2020'), '{seg}·{seg}');
      expect(
        routeShape('/api/v3/series/SecretTitleQZXW'),
        'api·v3·series·{seg}',
      );
      expect(routeShape('/api/v3/series/secret-slug'), 'api·v3·series·{seg}');
      expect(routeShape('/api/v3/movie/abcdef'), 'api·v3·movie·{seg}');
      expect(routeShape('/MediaCover/7/Secret.jpg'), 'MediaCover·{id}·{seg}');
      expect(routeShape('/api/v3/movie/../x'), 'api·v3·movie·{seg}·{seg}');
    });

    test('no output ever has a slash, a dot or a colon', () {
      for (final path in [
        '/api/v3/movie/5',
        '/MediaCover/5/poster.jpg',
        '/a.b/c:d/e%2Ff',
        'https://$_host:7878/radarr/api/v3/movie/5?x=1#f',
        '',
        '////',
        '/${'x' * 500}',
        '/a/b/c/d/e/f/g/h/i/j/k',
      ]) {
        final shape = routeShape(path);
        expect(shape, isNot(matches(RegExp(r'[/.:]'))), reason: path);
      }
    });

    test('drops host, query, fragment and the path prefix', () {
      expect(
        routeShape(
          'https://$_host:7878/radarr/api/v3/movie/5?apikey=$_key#f',
          pathPrefix: '/radarr',
        ),
        'api·v3·movie·{id}',
      );
      expect(routeShape('/api/v3/movie?term=$_title'), 'api·v3·movie');
      // A prefix only matches whole segments.
      expect(routeShape('/radarrx/api', pathPrefix: '/radarr'), '{seg}·api');
    });

    test('long paths are cut', () {
      expect(
        routeShape('/api/v3/movie/1/2/3/4/5/6/7/8/9'),
        'api·v3·movie·{id}·{id}·{id}·{id}·{id}·{more}',
      );
    });
  });

  group('LoggingInterceptor', () {
    test('logs success at debug: method, route, status and duration', () async {
      final out = _Lines();
      final dio = _dio(out, StubAdapter((o) => _json('[]')));
      await dio.get<Object>('/api/v3/movie/42', queryParameters: {'t': _title});
      expect(out.lines, hasLength(1));
      expect(out.lines.single.$1, LogLevel.debug);
      expect(
        out.lines.single.$2,
        matches(RegExp(r'^GET api·v3·movie·\{id\} -> 200, \d+ms$')),
      );
    });

    test('logs failures at warning with the category and status', () async {
      final out = _Lines();
      final dio = _dio(out, StubAdapter((o) => _json('', 401)));
      await expectLater(
        dio.get<Object>('/api/v3/movie'),
        throwsA(isA<DioException>()),
      );
      expect(out.lines.single.$1, LogLevel.warning);
      expect(
        out.lines.single.$2,
        matches(
          RegExp(
            r'^GET api·v3·movie failed category=auth_failed status=401, \d+ms$',
          ),
        ),
      );
    });

    test('a connection failure has a category and no status', () async {
      final out = _Lines();
      final dio = _dio(
        out,
        StubAdapter(
          (o) => throw DioException.connectionTimeout(
            timeout: const Duration(seconds: 1),
            requestOptions: o,
          ),
        ),
      );
      await expectLater(
        dio.post<Object>('/api/v3/command'),
        throwsA(isA<DioException>()),
      );
      expect(
        out.lines.single.$2,
        startsWith('POST api·v3·command failed category=timeout'),
      );
      expect(out.lines.single.$2, isNot(contains('status')));
    });

    test('debug lines are not produced below the debug level', () async {
      final out = _Lines();
      final dio = _dio(
        out,
        StubAdapter((o) => _json('[]')),
        min: LogLevel.info,
      );
      await dio.get<Object>('/api/v3/movie');
      expect(out.lines, isEmpty);
    });

    test('debug lines reach the opt-in log while it is on', () async {
      final diagnostics = DiagnosticsLog()
        ..enabled = true
        ..level = LogLevel.debug;
      final dio = Dio(BaseOptions(baseUrl: 'https://$_host'))
        ..httpClientAdapter = StubAdapter((o) => _json('[]'));
      dio.interceptors.add(
        LoggingInterceptor(
          AppLogger(diagnostics: diagnostics, sink: (_, _) {}),
        ),
      );
      await dio.get<Object>('/api/v3/movie');
      expect(diagnostics.length, 1);
      expect(diagnostics.entryAt(0).level, LogLevel.debug);
    });

    test(
      'canary: no key, host, port, title, userinfo or header leaks',
      () async {
        final out = _Lines();
        for (final status in [200, 401, 404, 500]) {
          final dio = _dio(
            out,
            StubAdapter((o) => _json('{"title":"$_title"}', status)),
            prefix: '/radarr',
          );
          for (final path in [
            '/api/v3/movie/lookup?term=$_title',
            '/api/v3/movie/7?apikey=$_key',
            'https://$_user:$_pass@$_host/radarr/api/v3/movie/$_title?x=$_key',
          ]) {
            try {
              await dio.get<Object>(
                path,
                data: {'title': _title, 'password': _pass},
                queryParameters: {'apikey': _key, 'term': _title},
              );
            } on DioException {
              // Failures are logged too.
            }
          }
        }
        expect(out.lines, isNotEmpty);
        for (final secret in [
          _host,
          '7878',
          _key,
          'CANARY',
          _user,
          _pass,
          _title,
          'Canary',
          'apikey',
          'Basic',
          _basic.substring(0, 8),
          '@',
          '?',
          'radarr/',
        ]) {
          expect(out.all, isNot(contains(secret)), reason: secret);
        }
      },
    );

    test('a request cancelled while in flight is not logged', () async {
      final out = _Lines();
      final started = Completer<void>();
      final dio = _dio(out, _HangingAdapter(started));
      final token = CancelToken();
      final result = dio.get<Object>('/api/v3/movie', cancelToken: token);
      final failure = expectLater(
        result,
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      await started.future;
      token.cancel();
      await failure;
      expect(out.lines, isEmpty);
    });

    test(
      'artwork: a success is not logged, a 404 is debug, the rest warn',
      () async {
        for (final (status, level) in [
          (200, null),
          (404, LogLevel.debug),
          (401, LogLevel.warning),
          (500, LogLevel.warning),
        ]) {
          final out = _Lines();
          final dio = _dio(out, StubAdapter((o) => _json('', status)));
          try {
            await dio.get<Object>('/MediaCover/9/poster.jpg');
          } on DioException {
            // Logged by the interceptor.
          }
          if (level == null) {
            expect(out.lines, isEmpty, reason: '$status');
          } else {
            expect(out.lines.single.$1, level, reason: '$status');
            expect(out.lines.single.$2, contains('MediaCover·{id}·poster_jpg'));
          }
        }
      },
    );

    test('an artwork attempt marked as part of a chain is not logged on 404 '
        '(the loader logs the whole attempt once)', () async {
      final out = _Lines();
      final dio = _dio(out, StubAdapter((o) => _json('', 404)));
      await expectLater(
        dio.get<Object>(
          '/MediaCover/9/poster.jpg',
          options: Options(extra: {artworkChainKey: true}),
        ),
        throwsA(isA<DioException>()),
      );
      expect(out.lines, isEmpty);
    });

    test(
      'a chained artwork attempt that fails otherwise still warns',
      () async {
        final out = _Lines();
        final dio = _dio(out, StubAdapter((o) => _json('', 500)));
        await expectLater(
          dio.get<Object>(
            '/MediaCover/9/poster.jpg',
            options: Options(extra: {artworkChainKey: true}),
          ),
          throwsA(isA<DioException>()),
        );
        expect(out.lines.single.$1, LogLevel.warning);
      },
    );

    test('of(dio) finds the attached interceptor', () {
      final dio = Dio();
      expect(LoggingInterceptor.of(dio), isNull);
      final i = LoggingInterceptor(AppLogger(sink: (_, _) {}));
      dio.interceptors.add(i);
      expect(LoggingInterceptor.of(dio), same(i));
    });

    test('artwork rejection logs the route, status and a coarse type', () {
      final out = _Lines();
      LoggingInterceptor(out.logger(), pathPrefix: '/radarr').artworkRejected(
        Uri.parse('https://$_host/radarr/MediaCover/9/poster.jpg?lastWrite=1'),
        status: 200,
        contentType: 'text/html; charset=$_title',
        isEmpty: false,
      );
      expect(
        out.lines.single.$2,
        'artwork GET MediaCover·{id}·poster_jpg rejected '
        'category=not_an_image status=200 type=html',
      );
      expect(out.lines.single.$1, LogLevel.warning);
      expect(out.all, isNot(contains(_host)));
      expect(out.all, isNot(contains(_title)));
    });

    test('the proxy line is logged once per server for the whole session', () {
      final out = _Lines();
      final session = <String>{};
      LoggingInterceptor build(String id) => LoggingInterceptor(
        out.logger(),
        kind: ServiceKind.radarr,
        serverId: id,
        announcedProxyServers: session,
      )..artworkProxyUnavailable();
      // The same server again, as when the connection provider rebuilds.
      build('a');
      build('a')
        ..artworkProxyUnavailable()
        ..artworkProxyUnavailable();
      expect(out.lines, hasLength(1));
      // Another server has its own line.
      build('b');
      expect(out.lines, hasLength(2));
      expect(out.all, isNot(contains('serverId')));
      expect(out.lines.map((l) => l.$2).toSet(), {
        'artwork_proxy_unavailable kind=radarr',
      });
    });
  });
}
