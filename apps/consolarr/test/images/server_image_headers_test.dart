// SPDX-License-Identifier: GPL-3.0-or-later

// Regression: image requests to the user's own server carry the same
// credentials and custom headers as API requests (Basic login of a reverse
// proxy, an identity-aware-proxy service token, the API key), on the real
// wire and through a redirect on the same origin. Adding the public image
// path must never change that. All values are built at run time.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/servers/application/auth_headers.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/src/images/public_artwork.dart';
import 'package:consolarr/src/images/secure_image_provider.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:security/security.dart';
import 'package:test_harness/test_harness.dart';

/// Fake credentials, assembled so no secret-shaped literal is in the source.
class _Fakes {
  final key = ['fake', 'key', DateTime.now().microsecondsSinceEpoch].join('-');
  final user = 'proxy-user-${'u' * 4}';
  final pass = ['pw', 'z' * 6, DateTime.now().microsecond].join('-');
  final tokenId = ['svc', 'id', 'q' * 5].join('-');
  final tokenSecret = ['svc', 'secret', 'r' * 7].join('-');

  static const idHeader = 'CF-Access-Client-Id';
  static const secretHeader = 'CF-Access-Client-Secret';

  String get basic => 'Basic ${base64.encode(utf8.encode('$user:$pass'))}';

  ServerCredentials get credentials => ServerCredentials(
    apiKey: key,
    username: user,
    password: pass,
    headers: [
      HeaderEntry(name: idHeader, value: tokenId),
      HeaderEntry(name: secretHeader, value: tokenSecret),
    ],
  );

  Map<String, String> expected() => {
    'x-api-key': key,
    'authorization': basic,
    'cf-access-client-id': tokenId,
    'cf-access-client-secret': tokenSecret,
  };
}

ServerProfile _profile(int port, ServiceKind kind) => ServerProfile.parse(
  id: 'p1',
  name: 'n',
  kind: kind,
  address: 'http://127.0.0.1:$port',
  allowCleartext: true,
  headerNames: const [_Fakes.idHeader, _Fakes.secretHeader],
).valueOrNull!;

final _png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0];

/// Top-level (an isolate sees only plain values). Starts a server, loads the
/// artwork of a lookup-less library movie through the app's own client and
/// header builder, and returns the headers the server saw per path.
Future<Map<String, Map<String, String>>> _wire(
  Map<String, String> fakes,
  List<String> redirects,
) async {
  final seen = <String, Map<String, String>>{};
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((r) async {
    seen[r.uri.path] = {
      for (final n in [
        'x-api-key',
        'authorization',
        'cf-access-client-id',
        'cf-access-client-secret',
      ])
        if (r.headers.value(n) != null) n: r.headers.value(n)!,
    };
    if (redirects.contains(r.uri.path)) {
      r.response
        ..statusCode = 302
        ..headers.set('location', '/api/v3/mediacover/7/poster.jpg');
    } else {
      r.response
        ..statusCode = 200
        ..headers.contentType = ContentType('image', 'png')
        ..add(_png);
    }
    await r.response.close();
  });
  final profile = _profile(server.port, ServiceKind.radarr);
  final dio = DefaultSecureHttpClientFactory(pins: InMemoryPinStore())
      .create(profile);
  dio.options.headers.addAll(
    buildAuthHeaders(
      profile,
      ServerCredentials(
        apiKey: fakes['key'],
        username: fakes['user'],
        password: fakes['pass'],
        headers: [
          HeaderEntry(name: _Fakes.idHeader, value: fakes['id']!),
          HeaderEntry(name: _Fakes.secretHeader, value: fakes['secret']!),
        ],
      ),
    ),
  );
  final client = RadarrClient(dio: dio);
  final uri = client.artworkUriFor([
    const ArrImage(type: ArrImageType.poster, url: '/MediaCover/7/poster.jpg'),
  ], ArrImageType.poster)!;
  final loadUri = redirects.isEmpty ? uri : uri.replace(path: redirects.first);
  await dio.getUri<List<int>>(
    loadUri,
    options: Options(
      responseType: ResponseType.bytes,
      extra: {maxResponseBytesKey: SecureNetworkImage.defaultMaxBytes},
    ),
  );
  await server.close(force: true);
  return seen;
}

void main() {
  final fakes = _Fakes();

  test('the app builds every credential header for the server', () {
    final profile = _profile(1, ServiceKind.radarr);
    final headers = buildAuthHeaders(profile, fakes.credentials);
    expect({
      for (final e in headers.entries) e.key.toLowerCase(): e.value,
    }, fakes.expected());
  });

  testWidgets('an image load carries the Basic login and every custom header', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final seen = <RequestOptions>[];
      final profile = _profile(1, ServiceKind.radarr);
      final dio = Dio(BaseOptions(baseUrl: profile.baseUri.toString()))
        ..options.headers.addAll(buildAuthHeaders(profile, fakes.credentials))
        ..httpClientAdapter = StubAdapter((o) {
          seen.add(o);
          return ResponseBody.fromBytes(
            _png,
            200,
            headers: {
              Headers.contentTypeHeader: ['image/png'],
            },
          );
        });
      final provider = SecureNetworkImage(
        dio: dio,
        uri: profile.baseUri.replace(path: '/api/v3/mediacover/7/poster.jpg'),
      );
      final done = Completer<void>();
      final stream = provider.resolve(ImageConfiguration.empty);
      stream.addListener(
        ImageStreamListener(
          (_, _) => done.complete(),
          // The stub bytes are not a decodable image; the request is the point.
          onError: (Object e, StackTrace? s) => done.complete(),
        ),
      );
      await done.future;
      expect(seen, hasLength(1));
      final sent = {
        for (final e in seen.single.headers.entries)
          e.key.toLowerCase(): e.value,
      };
      for (final e in fakes.expected().entries) {
        expect(sent[e.key], e.value, reason: e.key);
      }
      expect(seen.single.uri.toString(), isNot(contains(fakes.key)));
      expect(seen.single.uri.toString(), isNot(contains(fakes.pass)));
    });
  });

  test('on the wire the first request carries them', () async {
    final seen = await Isolate.run(
      () => _wire({
        'key': fakes.key,
        'user': fakes.user,
        'pass': fakes.pass,
        'id': fakes.tokenId,
        'secret': fakes.tokenSecret,
      }, const []),
    );
    expect(seen.keys, ['/api/v3/mediacover/7/poster.jpg']);
    expect(seen.values.single, fakes.expected());
  });

  test('on the wire a same-origin redirect keeps them', () async {
    final seen = await Isolate.run(
      () => _wire(
        {
          'key': fakes.key,
          'user': fakes.user,
          'pass': fakes.pass,
          'id': fakes.tokenId,
          'secret': fakes.tokenSecret,
        },
        const ['/MediaCover/7/poster.jpg'],
      ),
    );
    expect(
      seen.keys,
      containsAll([
        '/MediaCover/7/poster.jpg',
        '/api/v3/mediacover/7/poster.jpg',
      ]),
    );
    for (final headers in seen.values) {
      expect(headers, fakes.expected());
    }
  });

  test('the public image client is a different client with none of them', () {
    final factory = DefaultSecureHttpClientFactory(pins: InMemoryPinStore());
    final profile = _profile(1, ServiceKind.radarr);
    final server = factory.create(profile)
      ..options.headers.addAll(buildAuthHeaders(profile, fakes.credentials));
    final public = factory.createPublic(PublicHost.tmdbImages);
    expect(identical(public, server), isFalse);
    expect(
      public.options.headers.keys.map((k) => k.toLowerCase()),
      isNot(anyOf(contains('x-api-key'), contains('authorization'))),
    );
    final image = artworkImage(
      dio: server,
      uri: Uri.parse('http://127.0.0.1:1/MediaCoverProxy/${'a' * 8}/x.jpg'),
      publicArtwork: PublicArtwork(
        dio: public,
        uri: Uri.parse('https://image.tmdb.org/t/p/w500/x.jpg'),
      ),
    ) as PublicNetworkImage;
    expect(identical(image.dio, public), isTrue);
    expect(identical(image.dio, server), isFalse);
  });
}
