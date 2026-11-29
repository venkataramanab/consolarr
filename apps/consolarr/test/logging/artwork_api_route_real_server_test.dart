// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/src/images/secure_image_provider.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:security/security.dart';

/// A 1x1 PNG header is enough for the magic-number check.
final _png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0];

/// Top-level: the isolate sees only plain values, not the unsendable server.
/// Loads the poster of a movie the way the app does: the server-relative url
/// from the API, mapped by the client, fetched through the secure client with
/// the key in the header.
Future<(int?, bool)> _fetchPoster(int port, String key, String url) async {
  final profile = ServerProfile.parse(
    id: 'p',
    name: 'n',
    kind: ServiceKind.radarr,
    address: 'http://127.0.0.1:$port',
    allowCleartext: true,
  ).valueOrNull!;
  final dio = DefaultSecureHttpClientFactory(pins: InMemoryPinStore())
      .create(profile);
  dio.options.headers['X-Api-Key'] = key;
  final client = RadarrClient(dio: dio);
  final uri = client.artworkUriFor([
    ArrImage(type: ArrImageType.poster, url: url),
  ], ArrImageType.poster)!;
  try {
    final r = await dio.getUri<List<int>>(
      uri,
      options: Options(responseType: ResponseType.bytes),
    );
    return (r.statusCode, looksLikeSupportedImage(Uint8List.fromList(r.data!)));
  } on DioException catch (e) {
    return (e.response?.statusCode, false);
  }
}

Future<(int?, bool)> _inIsolate(int port, String key, String url) =>
    Isolate.run(() => _fetchPoster(port, key, url));

void main() {
  group('against a real local server with authentication enabled', () {
    late HttpServer server;
    final key = ['local', 'key', 'CANARY1111'].join('-');
    final seen = <String>[];

    setUp(() async {
      seen.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        final path = r.uri.path;
        seen.add(path);
        if (path.startsWith('/MediaCover/')) {
          // The UI route: cookie login only.
          r.response
            ..statusCode = 302
            ..headers.set('location', '/login?returnUrl=%2FMediaCover');
        } else if (path.startsWith('/api/v3/mediacover/')) {
          if (r.headers.value('x-api-key') == key) {
            r.response
              ..statusCode = 200
              ..headers.contentType = ContentType('image', 'png')
              ..add(_png);
          } else {
            r.response.statusCode = 401;
          }
        } else {
          r.response.statusCode = 404;
        }
        await r.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    test('the poster loads through the API route with the key', () async {
      final (status, isImage) = await _inIsolate(
        server.port,
        key,
        '/MediaCover/7/poster.jpg?h=abc',
      );
      expect(status, 200);
      expect(isImage, isTrue);
      expect(seen, ['/api/v3/mediacover/7/poster.jpg']);
    });

    test(
      'without the right key the API route answers 401, no redirect',
      () async {
        final (status, isImage) = await _inIsolate(
          server.port,
          'wrong',
          '/MediaCover/7/poster.jpg',
        );
        expect(status, 401);
        expect(isImage, isFalse);
        expect(seen, ['/api/v3/mediacover/7/poster.jpg']);
      },
    );
  });
}
