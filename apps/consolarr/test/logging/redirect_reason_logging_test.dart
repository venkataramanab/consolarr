// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/radarr/application/radarr_providers.dart';
import 'package:consolarr/shared/logging/logging_interceptor.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';
import 'package:security/security.dart';
import 'package:test_harness/test_harness.dart';

final _movie = RadarrMovie.fromJson({
  'id': 7,
  'title': 'Canary Movie Title',
  'sortTitle': 'canary movie title',
  'year': 2024,
  'status': 'released',
  'monitored': true,
  'images': [
    {'coverType': 'poster', 'url': '/radarr/MediaCover/7/poster.jpg'},
  ],
});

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

Future<Object?> _resolveError(ImageProvider provider) {
  final done = Completer<Object?>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      if (!done.isCompleted) done.complete(null);
      stream.removeListener(listener);
    },
    onError: (Object error, StackTrace? st) {
      if (!done.isCompleted) done.complete(error);
      stream.removeListener(listener);
    },
  );
  stream.addListener(listener);
  return done.future;
}

void main() {
  testWidgets('an image request refused for a downgrade logs the reason, the '
      'target relation and the status, and passes the strict scrubber', (
    tester,
  ) async {
    final diagnostics = _diagnostics();
    final requests = <String>[];
    final dio = Dio(BaseOptions(baseUrl: 'https://radarr.invalid:7878/radarr'))
      ..httpClientAdapter = StubAdapter((o) {
        requests.add(o.uri.path);
        throw DioException(
          requestOptions: o,
          type: DioExceptionType.unknown,
          error: const RedirectRefusedError(
            RedirectRefusalReason.downgrade,
            target: RedirectTargetRelation.sameHost,
            status: 302,
          ),
        );
      });
    dio.interceptors.add(
      LoggingInterceptor(
        AppLogger(diagnostics: diagnostics, sink: (_, _) {}),
        pathPrefix: '/radarr',
      ),
    );
    final source = ArtworkSource(
      dio: dio,
      api: RadarrClient(
        dio: dio,
        parseRunner: <T>(T Function() c) async => c(),
      ),
    );
    await tester.runAsync(() async {
      expect(await _resolveError(source.poster(_movie)!), isNotNull);
    });
    // Only a 404 is retried with another variant.
    expect(requests, ['/radarr/api/v3/mediacover/7/poster.jpg']);
    final lines = _lines(diagnostics);
    expect(lines, hasLength(1));
    expect(
      lines.single,
      matches(
        RegExp(
          r'^GET api·v3·mediacover·\{id\}·poster_jpg failed '
          r'category=redirect_refused reason=downgrade target=same_host '
          r'status=302, \d+ms$',
        ),
      ),
    );
    expect(diagnostics.entryAt(0).level, LogLevel.warning);
    _expectStrictClean(lines.single);
  });
}
