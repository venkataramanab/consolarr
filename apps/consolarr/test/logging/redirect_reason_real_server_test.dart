// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';
import 'dart:isolate';

import 'package:consolarr/shared/logging/logging_interceptor.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observability/observability.dart';
import 'package:security/security.dart';
import 'package:test_harness/test_harness.dart';

DiagnosticsLog _diagnostics() => DiagnosticsLog()
  ..enabled = true
  ..level = LogLevel.debug;

List<String> _lines(DiagnosticsLog d) => [
  for (var i = 0; i < d.length; i++) d.entryAt(i).message,
];

/// What a diagnostics line may contain: no URL punctuation at all.
void _expectStrictClean(String line) {
  for (final c in ['/', '.', ':']) {
    expect(line, isNot(contains(c)), reason: 'line has "$c": $line');
  }
  expect(const DiagnosticsScrubber().scrub(line), line);
  expect(line, isNot(contains('REDACTED')));
}

/// Top-level so the isolate closure captures nothing but plain values.
Future<List<String>> _request(
  int port,
  String method,
  String path,
  String? data,
) async {
  final diagnostics = _diagnostics();
  final profile = ServerProfile.parse(
    id: 'p',
    name: 'n',
    kind: ServiceKind.radarr,
    address: 'http://127.0.0.1:$port',
    allowCleartext: true,
  ).valueOrNull!;
  final dio = DefaultSecureHttpClientFactory(pins: InMemoryPinStore())
      .create(profile);
  dio.interceptors.add(
    LoggingInterceptor(AppLogger(diagnostics: diagnostics, sink: (_, _) {})),
  );
  try {
    await dio.request<Object>(
      path,
      data: data,
      options: Options(method: method),
    );
  } on DioException {
    // Logged as a failure.
  }
  return _lines(diagnostics);
}

/// Top-level: the closure sent to the isolate sees only these parameters, not
/// the test's scope (which holds the unsendable server).
Future<List<String>> _inIsolate(
  int port,
  String method,
  String path,
  String? data,
) => Isolate.run(() => _request(port, method, path, data));

void main() {
  group('against a real local server', () {
    late HttpServer server;
    late String Function(HttpRequest) location;
    var status = 302;

    setUp(() async {
      status = 302;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        r.response
          ..statusCode = status
          ..headers.set('location', location(r));
        await r.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    /// Runs one request through the real secure client and the interceptor
    /// in a fresh isolate (the test binding replaces `HttpClient` in this
    /// one) and returns the logged lines. Everything crossing the boundary is
    /// a plain value.
    Future<List<String>> run(String method, String path, {String? data}) =>
        _inIsolate(server.port, method, path, data);

    // Built at run time: no secret-shaped literal sits in the source.
    final canaryHost = ['canary', 'redirect'].join('-');
    final canarySegment = ['Canary', 'Segment', 'Title'].join('');
    final canaryToken = List.filled(12, 'q').join();
    final canaryKey = ['api', 'key'].join();

    test('nothing from the Location reaches the log, whatever the rule', () async {
      final locations = {
        'cross_host_cleartext':
            'http://$canaryHost.invalid:9999/$canarySegment/x?$canaryKey=$canaryToken',
        'scheme': 'ftp://$canaryHost.invalid/$canarySegment?t=$canaryToken',
        'bad_location': 'http://[$canaryHost/$canarySegment?t=$canaryToken',
      };
      for (final entry in locations.entries) {
        location = (_) => entry.value;
        final lines = await run('GET', '/MediaCover/7/poster.jpg');
        expect(lines, hasLength(1), reason: entry.key);
        final line = lines.single;
        expect(line, contains('category=redirect_refused'));
        expect(line, contains('reason=${entry.key}'));
        expect(line, contains('status=302'));
        for (final canary in [
          canaryHost,
          canarySegment,
          canaryToken,
          canaryKey,
          '9999',
          '${server.port}',
        ]) {
          expect(line, isNot(contains(canary)), reason: '${entry.key} $canary');
        }
        _expectStrictClean(line);
      }
    });

    test('a loop logs too_many_hops with the same host', () async {
      location = (_) => '/MediaCover/7/poster.jpg?t=$canaryToken';
      final line = (await run('GET', '/MediaCover/7/poster.jpg')).single;
      expect(
        line,
        contains('reason=too_many_hops target=same_host status=302'),
      );
      expect(line, isNot(contains(canaryToken)));
      _expectStrictClean(line);
    });

    test('a POST met by a 307 logs the method reason', () async {
      status = 307;
      location = (_) => '/api/v3/command';
      final line = (await run('POST', '/api/v3/command', data: 'a=b')).single;
      expect(
        line,
        startsWith(
          'POST api·v3·command failed category=redirect_refused '
          'reason=method target=same_host status=307',
        ),
      );
      _expectStrictClean(line);
    });

    test('a request to another origin logs first_hop_origin without a '
        'target or status', () async {
      location = (_) => '/';
      final line = (await run(
        'GET',
        'http://127.0.0.2:1/MediaCover/7/poster.jpg',
      )).single;
      expect(
        line,
        matches(
          RegExp(
            r'^GET MediaCover·\{id\}·poster_jpg failed '
            r'category=redirect_refused reason=first_hop_origin, \d+ms$',
          ),
        ),
      );
      _expectStrictClean(line);
    });
  });

  test('every reason, target and redirect status gives a line the strict '
      'scrubber leaves alone', () async {
    var count = 0;
    for (final reason in RedirectRefusalReason.values) {
      for (final target in [null, ...RedirectTargetRelation.values]) {
        for (final status in [null, 301, 302, 303, 307, 308]) {
          final diagnostics = _diagnostics();
          final dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
            ..httpClientAdapter = StubAdapter(
              (o) => throw DioException(
                requestOptions: o,
                type: DioExceptionType.unknown,
                error: RedirectRefusedError(
                  reason,
                  target: target,
                  status: status,
                ),
              ),
            )
            ..interceptors.add(
              LoggingInterceptor(
                AppLogger(diagnostics: diagnostics, sink: (_, _) {}),
              ),
            );
          await expectLater(
            dio.get<Object>('MediaCoverProxy/${'a' * 64}/${'b' * 32}.jpg'),
            throwsA(isA<DioException>()),
          );
          final line = _lines(diagnostics).single;
          expect(line, contains('reason=${reason.code}'));
          _expectStrictClean(line);
          count++;
        }
      }
    }
    expect(count, RedirectRefusalReason.values.length * 3 * 6);
  });
}
