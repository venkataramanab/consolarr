// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:security/security.dart';
import 'package:test/test.dart';

import 'support/certs.dart';
import 'support/connect_proxy.dart';
import 'support/test_server.dart';

/// A value that only looks like a credential at runtime.
String _fake(String label) => '$label-${'z' * 9}-${DateTime.now().microsecond}';

Future<AppError> _failure(Future<Object?> call) async {
  try {
    await call;
  } on DioException catch (e) {
    return appErrorFromDio(e);
  }
  fail('expected a failure');
}

/// The `dart` executable. Under `flutter test` (what the workspace runs)
/// `Platform.resolvedExecutable` is `flutter_tester`, which cannot run a
/// script, so the Flutter SDK's own `dart` (or the one on the path) is used.
String _dartExecutable() {
  final exe = Platform.resolvedExecutable;
  if (File(exe).uri.pathSegments.last.startsWith('dart')) return exe;
  final flutter = Platform.environment['FLUTTER_ROOT'];
  if (flutter != null) {
    final sdkDart = File('$flutter/bin/cache/dart-sdk/bin/dart');
    if (sdkDart.existsSync()) return sdkDart.path;
  }
  return 'dart';
}

/// Runs the harness script with a deadline, so a stuck child fails the test
/// with its output instead of hanging it.
Future<({int exitCode, String stdout, String stderr})> _runDart(
  List<String> args, {
  required Map<String, String> environment,
}) async {
  final p = await Process.start(
    _dartExecutable(),
    args,
    environment: environment,
  );
  final out = utf8.decodeStream(p.stdout);
  final err = utf8.decodeStream(p.stderr);
  final code = await p.exitCode.timeout(
    const Duration(minutes: 2),
    onTimeout: () {
      p.kill(ProcessSignal.sigkill);
      return -1;
    },
  );
  return (exitCode: code, stdout: await out, stderr: await err);
}

/// One production-path case: the server to reach and the roots handed to the
/// factory (see `production_path_probe.dart`).
typedef _Case = ({TestServer server, List<int>? public, List<int>? servers});

/// The requests of the production public client (no test connect) to
/// `image.tmdb.org`, one per case, in a single child process through a local
/// tunnel to each case's server. Returns each failure category code, or
/// `ok <status>`, in case order.
Future<List<String>> _production(List<_Case> cases) async {
  final proxy = await ConnectProxy.start([
    for (final c in cases) c.server.port,
  ]);
  final dir = Directory.systemTemp.createTempSync('probe');
  try {
    var n = 0;
    String path(List<int>? pem) {
      if (pem == null) return '-';
      return (File('${dir.path}/${n++}.pem')..writeAsBytesSync(pem)).path;
    }

    final tunnel = 'http://127.0.0.1:${proxy.port}';
    final r = await _runDart(
      [
        'test/support/production_path_probe.dart',
        for (final c in cases) '${path(c.public)},${path(c.servers)}',
      ],
      environment: {
        'https_proxy': tunnel,
        'HTTPS_PROXY': tunnel,
        'no_proxy': '',
        'NO_PROXY': '',
      },
    );
    expect(r.exitCode, 0, reason: r.stderr);
    expect(proxy.requested, everyElement('${MetadataHosts.tmdbImages}:443'));
    expect(proxy.requested, hasLength(cases.length));
    return r.stdout.trim().split('\n');
  } finally {
    dir.deleteSync(recursive: true);
    await proxy.close();
  }
}

void main() {
  late CertFactory certs;
  late TestCa ca;
  final servers = <TestServer>[];

  setUpAll(() {
    certs = CertFactory.create();
    ca = certs.ca();
  });
  tearDownAll(() => certs.dispose());
  tearDown(() async {
    for (final s in servers) {
      await s.close();
    }
    servers.clear();
  });

  /// A TLS server whose certificate is valid for every public host name.
  Future<TestServer> serve({TestCert? cert, Handler? handler}) async {
    final c =
        cert ??
        ca.issue(
          san:
              'DNS:${MetadataHosts.tmdbApi},DNS:${MetadataHosts.tmdbImages},'
              'DNS:${MetadataHosts.tvdbArtwork}',
        );
    final s = await TestServer.start(cert: c, handler: handler);
    servers.add(s);
    return s;
  }

  /// A factory whose public hosts connect to [s] (the TLS name stays the real
  /// one, so hostname verification is exercised). Trusts the test CA only
  /// when [trustCa].
  DefaultSecureHttpClientFactory factory(
    TestServer s, {
    bool trustCa = true,
    HttpLimits limits = const HttpLimits(),
    List<String>? connects,
  }) => DefaultSecureHttpClientFactory(
    pins: InMemoryPinStore(),
    limits: limits,
    publicTestRootsPem: trustCa ? ca.pemBytes : null,
    publicConnect: (h) {
      connects?.add(h.code);
      return Socket.connect('127.0.0.1', s.port);
    },
  );

  Uri imageUri([String file = 'a.jpg']) =>
      Uri.parse('https://${MetadataHosts.tmdbImages}/t/p/w500/$file');

  void redirect(HttpRequest r, int status, String location) {
    r.response
      ..statusCode = status
      ..headers.set('location', location);
  }

  group('what is sent', () {
    test('a plain image request reaches the host and succeeds', () async {
      final s = await serve(
        handler: (r) => r.response
          ..headers.contentType = ContentType('image', 'jpeg')
          ..add([0xFF, 0xD8, 0xFF]),
      );
      final dio = factory(s).createPublic(PublicHost.tmdbImages);
      final r = await dio.getUri<List<int>>(
        imageUri(),
        options: Options(responseType: ResponseType.bytes),
      );
      expect(r.statusCode, 200);
      expect(r.data, [0xFF, 0xD8, 0xFF]);
      expect(s.seen.single.uri.path, '/t/p/w500/a.jpg');
    });

    test(
      'no server header, key, cookie or login reaches a public host',
      () async {
        final s = await serve();
        final dio = factory(s).createPublic(PublicHost.tmdbImages);
        final probe = _fake('probe');
        // Everything a caller could attach, on the client and on the request.
        dio.options.headers.addAll({
          'X-Api-Key': probe,
          'Authorization': 'Basic ${_fake('basic')}',
          'Cookie': 'SID=$probe',
          'CF-Access-Client-Id': probe,
          'X-Custom': probe,
        });
        await dio.getUri<Object>(
          imageUri(),
          options: Options(
            headers: {
              'x-api-key': probe,
              'Proxy-Authorization': probe,
              'Authorization': 'Bearer $probe',
            },
          ),
        );
        final sent = s.seen.single.headers;
        expect(sent.keys, isNot(contains('x-api-key')));
        expect(sent.keys, isNot(contains('authorization')));
        expect(sent.keys, isNot(contains('proxy-authorization')));
        expect(sent.keys, isNot(contains('cookie')));
        expect(sent.keys, isNot(contains('cf-access-client-id')));
        expect(sent.keys, isNot(contains('x-custom')));
        expect(sent.values.any((v) => v.contains(probe)), isFalse);
        expect(sent.keys, isNot(contains('referer')));
        expect(sent.keys, isNot(contains('origin')));
      },
    );

    test(
      'the bearer token goes only to the API host, and only as Bearer',
      () async {
        final s = await serve();
        final token = _fake('tok');
        final api = factory(s).createPublic(PublicHost.tmdbApi);
        await api.getUri<Object>(
          Uri.parse('https://${MetadataHosts.tmdbApi}/3/configuration'),
          options: Options(headers: {'Authorization': 'Bearer $token'}),
        );
        expect(s.seen.last.headers['authorization'], 'Bearer $token');

        await api.getUri<Object>(
          Uri.parse('https://${MetadataHosts.tmdbApi}/3/configuration'),
          options: Options(headers: {'Authorization': 'Basic $token'}),
        );
        expect(s.seen.last.headers.keys, isNot(contains('authorization')));

        // Never to an image host, even when asked.
        final img = factory(s).createPublic(PublicHost.tmdbImages);
        await img.getUri<Object>(
          imageUri(),
          options: Options(headers: {'Authorization': 'Bearer $token'}),
        );
        expect(s.seen.last.headers.keys, isNot(contains('authorization')));
      },
    );

    test('a bearer token never travels in the URL', () async {
      final s = await serve();
      final api = factory(s).createPublic(PublicHost.tmdbApi);
      final err = await _failure(
        api.getUri<Object>(
          Uri.parse(
            'https://${MetadataHosts.tmdbApi}/3/x?api_key=${_fake('k')}',
          ),
        ),
      );
      expect(err.category, ErrorCategory.parseError);
      expect(s.seen, isEmpty);
    });
  });

  group('which host', () {
    test('another host is refused before any connection', () async {
      final s = await serve();
      final connects = <String>[];
      final dio = factory(
        s,
        connects: connects,
      ).createPublic(PublicHost.tmdbImages);
      for (final url in [
        'https://example.invalid/t/p/w500/a.jpg',
        'https://${MetadataHosts.tvdbArtwork}/banners/a.jpg',
        'https://${MetadataHosts.tmdbApi}/3/configuration',
        'https://sub.${MetadataHosts.tmdbImages}/a.jpg',
        'https://${MetadataHosts.tmdbImages}.example.invalid/a.jpg',
        'https://${MetadataHosts.tmdbImages}:8443/t/p/w500/a.jpg',
        'https://user@${MetadataHosts.tmdbImages}/t/p/w500/a.jpg',
        'https://192.0.2.1/t/p/w500/a.jpg',
      ]) {
        final err = await _failure(dio.getUri<Object>(Uri.parse(url)));
        expect(err.category, ErrorCategory.redirectRefused, reason: url);
        expect(
          (err as RedirectRefusedError).reason,
          RedirectRefusalReason.firstHopOrigin,
          reason: url,
        );
      }
      expect(connects, isEmpty);
      expect(s.seen, isEmpty);
    });

    test('plain http is refused: there is no cleartext option', () async {
      final s = await serve();
      final connects = <String>[];
      final dio = factory(
        s,
        connects: connects,
      ).createPublic(PublicHost.tmdbImages);
      final err = await _failure(
        dio.getUri<Object>(Uri.parse('http://${MetadataHosts.tmdbImages}/a')),
      );
      expect(err.category, ErrorCategory.cleartextRefused);
      expect(connects, isEmpty);
      expect(s.seen, isEmpty);
    });

    test('other schemes are refused before any connection', () async {
      final s = await serve();
      final connects = <String>[];
      final dio = factory(
        s,
        connects: connects,
      ).createPublic(PublicHost.tmdbImages);
      final err = await _failure(
        dio.getUri<Object>(Uri.parse('ftp://${MetadataHosts.tmdbImages}/a')),
      );
      expect(
        err.category,
        anyOf(ErrorCategory.parseError, ErrorCategory.redirectRefused),
      );
      expect(connects, isEmpty);
      expect(s.seen, isEmpty);
    });

    test('a request that is not a read is refused, nothing is sent', () async {
      final s = await serve();
      final connects = <String>[];
      final dio = factory(
        s,
        connects: connects,
      ).createPublic(PublicHost.tmdbApi);
      for (final method in ['POST', 'PUT', 'DELETE', 'PATCH']) {
        final err = await _failure(
          dio.request<Object>(
            '/3/x',
            data: {'a': 1},
            options: Options(method: method),
          ),
        );
        expect(err.category, ErrorCategory.parseError, reason: method);
      }
      expect(connects, isEmpty);
    });
  });

  group('redirects', () {
    for (final (name, target) in [
      ('another host', 'https://example.invalid/t/p/w500/a.jpg'),
      ('another public host', 'https://${MetadataHosts.tvdbArtwork}/a/b.jpg'),
      (
        'a lookalike host',
        'https://${MetadataHosts.tmdbImages}.example.invalid/a',
      ),
      ('another port', 'https://${MetadataHosts.tmdbImages}:8443/a'),
      ('a downgrade to http', 'http://${MetadataHosts.tmdbImages}/a'),
      ('a scheme that is not http', 'ftp://${MetadataHosts.tmdbImages}/a'),
    ]) {
      test('off-host redirect is refused: $name', () async {
        final s = await serve(handler: (r) => redirect(r, 302, target));
        final connects = <String>[];
        final dio = factory(
          s,
          connects: connects,
        ).createPublic(PublicHost.tmdbImages);
        final err = await _failure(dio.getUri<Object>(imageUri()));
        expect(err.category, ErrorCategory.redirectRefused);
        // One connection only: the target was never contacted.
        expect(connects, hasLength(1));
        expect(s.seen, hasLength(1));
      });
    }

    test(
      'a redirect on the same host is followed, without extra headers',
      () async {
        final s = await serve(
          handler: (r) {
            if (r.uri.path.endsWith('/a.jpg')) {
              redirect(r, 302, '/t/p/w500/b.jpg');
            }
          },
        );
        final dio = factory(s).createPublic(PublicHost.tmdbImages);
        final r = await dio.getUri<Object>(imageUri());
        expect(r.statusCode, 200);
        expect(s.seen.map((e) => e.uri.path), [
          '/t/p/w500/a.jpg',
          '/t/p/w500/b.jpg',
        ]);
      },
    );

    for (final (name, location) in [
      ('api_key', '/t/p/w500/b.jpg?api_key=x'),
      ('a token', '/t/p/w500/b.jpg?access-token=x'),
      ('an auth value', '/t/p/w500/b.jpg?auth=x'),
      (
        'an absolute same-origin URL',
        'https://${MetadataHosts.tmdbImages}/t/p/w500/b.jpg?Api_Key=x',
      ),
    ]) {
      test('a same-origin redirect to a URL with $name is refused', () async {
        final s = await serve(
          handler: (r) {
            if (r.uri.path.endsWith('/a.jpg')) redirect(r, 302, location);
          },
        );
        final dio = factory(s).createPublic(PublicHost.tmdbImages);
        final err = await _failure(dio.getUri<Object>(imageUri()));
        expect(err.category, ErrorCategory.parseError);
        // Only the first hop was requested; the target never was.
        expect(s.seen.map((e) => e.uri.path), ['/t/p/w500/a.jpg']);
      });
    }

    test('a secret query on a later hop is refused too', () async {
      final s = await serve(
        handler: (r) {
          if (r.uri.path.endsWith('/a.jpg'))
            redirect(r, 302, '/t/p/w500/b.jpg');
          if (r.uri.path.endsWith('/b.jpg')) {
            redirect(r, 302, '/t/p/w500/c.jpg?apikey=x');
          }
        },
      );
      final dio = factory(s).createPublic(PublicHost.tmdbImages);
      final err = await _failure(dio.getUri<Object>(imageUri()));
      expect(err.category, ErrorCategory.parseError);
      expect(s.seen.map((e) => e.uri.path), [
        '/t/p/w500/a.jpg',
        '/t/p/w500/b.jpg',
      ]);
    });

    test('a redirect loop ends at the hop limit', () async {
      final s = await serve(
        handler: (r) => redirect(r, 302, '/t/p/w500/loop.jpg'),
      );
      final dio = factory(s).createPublic(PublicHost.tmdbImages);
      final err = await _failure(dio.getUri<Object>(imageUri()));
      expect(err.category, ErrorCategory.redirectRefused);
      expect(
        (err as RedirectRefusedError).reason,
        RedirectRefusalReason.tooManyHops,
      );
    });
  });

  group('trust', () {
    test('a certificate the system does not trust fails closed', () async {
      final s = await serve();
      final dio = factory(
        s,
        trustCa: false,
      ).createPublic(PublicHost.tmdbImages);
      final err = await _failure(dio.getUri<Object>(imageUri()));
      expect(err.category, ErrorCategory.tlsUntrusted);
      // A plain typed error: no certificate to confirm, no trust prompt.
      expect(err, isNot(isA<CertificateDecisionRequired>()));
      expect(s.seen, isEmpty);
    });

    test('a self-signed certificate for the host fails closed', () async {
      final self = certs.selfSigned(san: 'DNS:${MetadataHosts.tmdbImages}');
      final s = await serve(cert: self);
      final dio = factory(s).createPublic(PublicHost.tmdbImages);
      final err = await _failure(dio.getUri<Object>(imageUri()));
      expect(err.category, ErrorCategory.tlsUntrusted);
      expect(s.seen, isEmpty);
    });

    test('a trusted certificate for another name fails closed', () async {
      final wrong = ca.issue(san: 'DNS:example.invalid');
      final s = await serve(cert: wrong);
      final dio = factory(s).createPublic(PublicHost.tmdbImages);
      final err = await _failure(dio.getUri<Object>(imageUri()));
      expect(err.category, ErrorCategory.tlsUntrusted);
      expect(s.seen, isEmpty);
    });

    test('a CA trusted for servers is not trusted for a public host', () async {
      // The server-side extra roots exist only for unpinned servers.
      final s = await serve();
      final f = DefaultSecureHttpClientFactory(
        pins: InMemoryPinStore(),
        additionalTrustedRootsPem: ca.pemBytes,
        publicConnect: (_) => Socket.connect('127.0.0.1', s.port),
      );
      final err = await _failure(
        f.createPublic(PublicHost.tmdbImages).getUri<Object>(imageUri()),
      );
      expect(err.category, ErrorCategory.tlsUntrusted);
      expect(s.seen, isEmpty);
    });

    test('the same CA still works for a server profile', () async {
      // Guards the test above: the roots are real, only public ignores them.
      final s = await serve(cert: ca.issue(san: 'DNS:localhost'));
      final f = DefaultSecureHttpClientFactory(
        pins: InMemoryPinStore(),
        additionalTrustedRootsPem: ca.pemBytes,
      );
      final profile = ServerProfile.parse(
        id: 'p1',
        name: 'Test',
        kind: ServiceKind.sonarr,
        address: 'https://localhost:${s.port}',
        allowCleartext: false,
        authMode: AuthMode.apiKey,
      ).valueOrNull!;
      final r = await f.create(profile).get<Object>('/x');
      expect(r.statusCode, 200);
    });

    test(
      'a stored pin or server trust never applies to a public host',
      () async {
        // The server's own self-signed certificate, pinned for a profile, does
        // not make a public host with that certificate acceptable.
        final self = certs.selfSigned(san: 'DNS:${MetadataHosts.tmdbImages}');
        final s = await serve(cert: self);
        final pins = InMemoryPinStore();
        final profile = ServerProfile.parse(
          id: 'p1',
          name: 'Test',
          kind: ServiceKind.sonarr,
          address: 'https://127.0.0.1:${s.port}',
          allowCleartext: false,
          authMode: AuthMode.apiKey,
        ).valueOrNull!;
        final key = PinKey.forProfile(profile);
        final fp = CertificateFingerprint.parse(self.sha256Hex);
        await pins.write(
          key,
          fp,
          UserPinConfirmation.userAccepted(key: key, fingerprint: fp),
        );
        final dio = DefaultSecureHttpClientFactory(
          pins: pins,
          publicConnect: (_) => Socket.connect('127.0.0.1', s.port),
        ).createPublic(PublicHost.tmdbImages);
        final err = await _failure(dio.getUri<Object>(imageUri()));
        expect(err.category, ErrorCategory.tlsUntrusted);
      },
    );
  });

  group('trust, production TLS path (no test connect)', () {
    // The client is the production one, exactly as the app builds it. Only
    // the route to the local servers is the harness's tunnel. One child
    // process runs every case (a process start under a loaded machine is slow).
    test(
      'untrusted, self-signed, wrong-name and server-only roots fail closed',
      () async {
        final tls = ErrorCategory.tlsUntrusted.code;
        final unknownCa = await serve();
        final serverRootsOnly = await serve();
        final selfSigned = await serve(
          cert: certs.selfSigned(san: 'DNS:${MetadataHosts.tmdbImages}'),
        );
        final wrongName = await serve(
          cert: ca.issue(san: 'DNS:example.invalid'),
        );
        final good = await serve();

        final out = await _production([
          (server: unknownCa, public: null, servers: null),
          // The roots of a self-hosted server never apply to a public host.
          (server: serverRootsOnly, public: null, servers: ca.pemBytes),
          (server: selfSigned, public: null, servers: null),
          (server: wrongName, public: ca.pemBytes, servers: null),
          // The harness can succeed: without this the cases above could pass
          // because the tunnel is broken.
          (server: good, public: ca.pemBytes, servers: null),
        ]);

        expect(out, [tls, tls, tls, tls, 'ok 200']);
        for (final s in [unknownCa, serverRootsOnly, selfSigned, wrongName]) {
          expect(s.seen, isEmpty);
        }
        expect(good.seen, hasLength(1));
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  });

  group('limits', () {
    test('a body over the cap fails with response_too_large', () async {
      final s = await serve(handler: (r) => r.response.add(List.filled(64, 1)));
      final dio = factory(
        s,
        limits: const HttpLimits(maxResponseBytes: 16),
      ).createPublic(PublicHost.tmdbImages);
      final err = await _failure(
        dio.getUri<List<int>>(
          imageUri(),
          options: Options(responseType: ResponseType.bytes),
        ),
      );
      expect(err.category, ErrorCategory.responseTooLarge);
    });

    test(
      'a per-request cap overrides the default, as for the server client',
      () async {
        final s = await serve(
          handler: (r) => r.response.add(List.filled(64, 1)),
        );
        final dio = factory(s).createPublic(PublicHost.tmdbImages);
        final err = await _failure(
          dio.getUri<List<int>>(
            imageUri(),
            options: Options(
              responseType: ResponseType.bytes,
              extra: {maxResponseBytesKey: 8},
            ),
          ),
        );
        expect(err.category, ErrorCategory.responseTooLarge);
      },
    );

    test('the whole request has a deadline', () async {
      final s = await serve(
        handler: (r) async => Future<void>.delayed(const Duration(seconds: 3)),
      );
      final dio = factory(
        s,
        limits: const HttpLimits(
          requestDeadline: Duration(milliseconds: 300),
          receiveTimeout: Duration(seconds: 10),
        ),
      ).createPublic(PublicHost.tmdbImages);
      final err = await _failure(dio.getUri<Object>(imageUri()));
      expect(err.category, ErrorCategory.timeout);
    });

    test('the client carries the same timeouts as the server client', () {
      final s = DefaultSecureHttpClientFactory(
        pins: InMemoryPinStore(),
        limits: const HttpLimits(
          connectTimeout: Duration(seconds: 3),
          sendTimeout: Duration(seconds: 4),
          receiveTimeout: Duration(seconds: 5),
        ),
      ).createPublic(PublicHost.tmdbImages);
      expect(s.options.connectTimeout, const Duration(seconds: 3));
      expect(s.options.sendTimeout, const Duration(seconds: 4));
      expect(s.options.receiveTimeout, const Duration(seconds: 5));
      expect(s.options.baseUrl, 'https://${MetadataHosts.tmdbImages}');
      expect(
        s.options.headers.keys.map((k) => k.toLowerCase()).toSet().difference({
          'content-type',
        }),
        isEmpty,
      );
    });
  });
}
