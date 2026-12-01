// SPDX-License-Identifier: GPL-3.0-or-later

// The user's TMDB token over a real TLS connection. A recording local server
// stands in for the public hosts (the host names, the TLS name checks and the
// production public client stay as they are; only the socket is redirected),
// and every place the token could escape is scanned for a run-time canary:
// the request line and query, every header but one, the log, the diagnostics
// bundle, analytics events and crash payloads.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:consolarr/features/settings/application/settings_providers.dart';
import 'package:consolarr/features/settings/domain/app_settings.dart';
import 'package:consolarr/src/first_frame.dart';
import 'package:consolarr/src/images/public_artwork.dart';
import 'package:consolarr/src/images/public_artwork_providers.dart';
import 'package:consolarr/src/metadata/tmdb_providers.dart';
import 'package:consolarr/src/providers.dart';
import 'package:core/core.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observability/observability.dart';
import 'package:security/security.dart';
import 'package:test_harness/test_harness.dart';

import '../settings/screens_support.dart';
import '../support/recording_tls_server.dart';

/// A token-shaped canary built at run time (never a literal).
String _canary() =>
    'cn${'x9' * 24}.${DateTime.now().microsecondsSinceEpoch}-tail';

const _jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0, 16, 0x4A, 0x46, 0x49, 0x46, 0, 1];

void _json(HttpRequest r, Object body, [int status = 200]) {
  r.response
    ..statusCode = status
    ..headers.contentType = ContentType.json
    ..write(body is String ? body : _encode(body));
}

String _encode(Object body) => jsonEncode(body);

void _tmdb(HttpRequest r) {
  final path = r.uri.path;
  if (path == '/3/authentication') {
    _json(r, {'success': true});
  } else if (path.startsWith('/3/find/')) {
    _json(r, {
      'tv_results': [
        {'id': 4242},
      ],
    });
  } else if (path.endsWith('/credits')) {
    _json(r, {
      'cast': [
        {'name': 'A Person', 'character': 'A Role', 'profile_path': '/pp1.jpg'},
      ],
    });
  } else if (path.endsWith('/videos')) {
    _json(r, {
      'results': [
        {'key': 'abcDEF12345', 'site': 'YouTube', 'type': 'Trailer'},
      ],
    });
  } else if (path.startsWith('/t/p/')) {
    r.response
      ..headers.contentType = ContentType('image', 'jpeg')
      ..add(_jpeg);
  } else {
    _json(r, {}, 404);
  }
}

class _App {
  _App({
    required this.container,
    required this.logLines,
    required this.harness,
  });

  final ProviderContainer container;
  final List<String> logLines;
  final ScreenHarness harness;

  RecordingAnalytics get analytics => harness.base.analytics;
  RecordingCrashReporter get crash => harness.base.crash;
}

void main() {
  late RecordingTlsServer server;

  setUp(() async {
    server = await RecordingTlsServer.start(
      hosts: MetadataHosts.all,
      handler: _tmdb,
    );
  });
  tearDown(() => server.close());

  Future<_App> start(
    WidgetTester tester, {
    required String token,
    bool enabled = true,
  }) async {
    final lines = <String>[];
    final h = ScreenHarness(
      stored: {
        if (enabled) SettingsKeys.enhancedMetadata: '1',
        SettingsKeys.diagnosticsEnabled: '1',
        SettingsKeys.diagnosticsLevel: 'debug',
      },
    );
    final container = ProviderContainer(
      overrides: [
        // Settings, servers, clock, analytics and crash sinks: the fakes every
        // settings screen test uses.
        ...h.overrides,
        secretStoreProvider.overrideWithValue(
          InMemorySecretStore({TmdbToken.secretKey: token}),
        ),
        loggerProvider.overrideWith(
          (ref) => AppLogger(
            sink: (_, m) => lines.add(m),
            minLevel: LogLevel.debug,
            diagnostics: ref.watch(diagnosticsLogProvider),
          ),
        ),
        // The production public client; only the socket is redirected.
        secureHttpClientFactoryProvider.overrideWithValue(
          DefaultSecureHttpClientFactory(
            pins: InMemoryPinStore(),
            publicTestRootsPem: server.caPem,
            publicConnect: (_) =>
                Socket.connect(InternetAddress.loopbackIPv4, server.port),
          ),
        ),
      ],
    );
    container.read(firstFrameDoneProvider.notifier).markDone();
    container.read(settingsProvider);
    // (The test's own clock: `Future.delayed` would never fire here.)
    await tester.pump();
    await tester.pump();
    return _App(container: container, logLines: lines, harness: h);
  }

  /// Everything a user could share or a service could receive.
  /// Everything a user could share or a service could receive: the platform
  /// log lines, the diagnostics text built from the in-app log with **no**
  /// known values (so it shows the token never reached the log at all, not
  /// that the scrubber caught it), analytics events and crash payloads.
  List<String> everywhere(_App app) {
    final bundle = DiagnosticsBundle.build(
      info: const DiagnosticsInfo(
        appVersion: 'test',
        buildMode: 'debug',
        platform: 'test',
        locale: 'en',
      ),
      errorCategories: const [],
      entries: app.container.read(diagnosticsLogProvider).entries,
    );
    return [
      ...app.logLines,
      bundle.text,
      ...app.analytics.events,
      ...[for (final e in app.crash.errors) '$e'],
    ];
  }

  Future<void> exercise(_App app) async {
    final c = app.container;
    expect(await c.read(tmdbTokenProvider.notifier).test(), TmdbTokenCheck.ok);
    final extras = await c.read(
      tmdbSeriesExtrasProvider((tmdbId: null, tvdbId: 1001)).future,
    );
    expect(extras.status, TmdbExtrasStatus.ready);
    // A headshot from the image host, through the same public client path.
    final art = c
        .read(publicArtworkSourceProvider)!
        .forUri(extras.cast.single.photo!)!;
    final done = Completer<void>();
    final stream = PublicNetworkImage(
      dio: art.dio,
      uri: art.uri,
    ).resolve(ImageConfiguration.empty);
    stream.addListener(
      ImageStreamListener(
        (_, _) => done.complete(),
        onError: (_, _) => done.complete(),
      ),
    );
    await done.future;
  }

  testWidgets('the token is only ever an Authorization header to the API '
      'host; nowhere else', (tester) async {
    // The app and its providers live in the test's own zone; only what opens
    // sockets runs in real time.
    {
      final token = _canary();
      final app = await start(tester, token: token);
      addTearDown(app.container.dispose);
      final recorder = AccessRecorder();
      await tester.runAsync(
        () => recordNetworkWhile(recorder, () => exercise(app)),
      );
      expect(recorder.events, contains('network: HttpClient created'));

      // Requests reached the (redirected) public hosts and nothing else.
      expect(server.seen, isNotEmpty);
      final apiHost = MetadataHosts.tmdbApi;
      final apiRequests = [
        for (final r in server.seen)
          if (r.host == apiHost) r,
      ];
      final imageRequests = [
        for (final r in server.seen)
          if (r.host == MetadataHosts.tmdbImages) r,
      ];
      expect(apiRequests.map((r) => r.path).toList()..sort(), [
        '/3/authentication',
        '/3/find/1001',
        '/3/tv/4242/credits',
        '/3/tv/4242/videos',
      ]);
      expect(imageRequests.single.path, '/t/p/w185/pp1.jpg');
      expect(
        server.seen.length,
        apiRequests.length + imageRequests.length,
        reason: 'no request to any other host name',
      );

      for (final r in apiRequests) {
        expect(r.method, 'GET');
        expect(r.headers['authorization'], 'Bearer $token');
        // Not in the target, the query or any other header.
        expect(r.requestLine, isNot(contains(token)));
        expect(r.query, isNot(contains(token)));
        for (final e in r.headers.entries) {
          if (e.key == 'authorization') continue;
          expect(e.value, isNot(contains(token)), reason: e.key);
        }
        expect(r.headers.keys, isNot(contains('cookie')));
        expect(r.headers.keys, isNot(contains('x-api-key')));
      }
      for (final r in imageRequests) {
        expect(r.everything, isNot(contains(token)));
        expect(r.headers.keys, isNot(contains('authorization')));
      }

      // Not in the log, the diagnostics bundle, an event or a crash payload.
      final out = everywhere(app);
      expect(out.join('\n'), isNot(contains(token)));
      // The request log did run, with closed words only.
      expect(
        app.logLines,
        contains(startsWith('public tmdb_api GET ')),
        reason: 'the public request log is part of what was scanned',
      );
      expect(app.analytics.events, isEmpty);
      expect(app.crash.errors, isEmpty);
    }
  });

  testWidgets('a rejected token (401) leaks nothing either, and is not '
      'sent again', (tester) async {
    server.handler = (r) => _json(r, {'success': false}, 401);
    final token = _canary();
    final app = await start(tester, token: token);
    addTearDown(app.container.dispose);
    final ids = (tmdbId: 1399, tvdbId: null);
    await tester.runAsync(
      () => recordNetworkWhile(AccessRecorder(), () async {
        final c = app.container;
        final extras = await c.read(tmdbSeriesExtrasProvider(ids).future);
        expect(extras.status, TmdbExtrasStatus.rejected);
        expect(c.read(tmdbTokenProvider).value, TmdbTokenStatus.rejected);
        final before = server.seen.length;
        c.invalidate(tmdbSeriesExtrasProvider(ids));
        final again = await c.read(tmdbSeriesExtrasProvider(ids).future);
        expect(again.status, TmdbExtrasStatus.rejected);
        expect(server.seen.length, before, reason: 'no second try');
      }),
    );
    final out = everywhere(app);
    expect(out.join('\n'), isNot(contains(token)));
    for (final r in server.seen) {
      expect(r.requestLine, isNot(contains(token)));
    }
    expect(app.crash.errors, isEmpty);
  });

  testWidgets('setting on without a token: no request reaches the API host', (
    tester,
  ) async {
    // A stored value that is not a token reads as "no token".
    final app = await start(tester, token: 'short');
    addTearDown(app.container.dispose);
    await tester.runAsync(
      () => recordNetworkWhile(AccessRecorder(), () async {
        final extras = await app.container.read(
          tmdbSeriesExtrasProvider((tmdbId: 1399, tvdbId: 1001)).future,
        );
        expect(extras.status, TmdbExtrasStatus.needsToken);
      }),
    );
    expect(server.seen.where((r) => r.host == MetadataHosts.tmdbApi), isEmpty);
  });

  testWidgets('setting off: not one connection, even with a token saved', (
    tester,
  ) async {
    final token = _canary();
    final app = await start(tester, token: token, enabled: false);
    addTearDown(app.container.dispose);
    final recorder = AccessRecorder();
    await tester.runAsync(
      () => recordNetworkWhile(recorder, () async {
        final c = app.container;
        expect(c.read(tmdbClientProvider), isNull);
        expect(c.read(publicArtworkSourceProvider), isNull);
        final extras = await c.read(
          tmdbSeriesExtrasProvider((tmdbId: 1399, tvdbId: 1001)).future,
        );
        expect(extras.status, TmdbExtrasStatus.off);
        expect(
          await c.read(tmdbTokenProvider.notifier).test(),
          TmdbTokenCheck.unavailable,
        );
      }),
    );
    expect(recorder.events, isEmpty);
    expect(server.seen, isEmpty);
  });
}
