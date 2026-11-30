// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/shared/logging/logging_interceptor.dart';
import 'package:consolarr/src/images/public_artwork.dart';
import 'package:consolarr/src/images/secure_image_provider.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observability/observability.dart';
import 'package:security/security.dart';
import 'package:test_harness/test_harness.dart';

const _good = 'https://image.tmdb.org/t/p/w500/abc_DEF-1.jpg';
final _hash = 'ab' * 32;

const _pngBytes = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0];
const _jpegBytes = [0xFF, 0xD8, 0xFF, 0xE0, 0, 0];
const _gifBytes = [0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0, 0];
final _webpBytes = [...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WEBP'.codeUnits, 0, 0];

Future<Uint8List> _png() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    const ui.Rect.fromLTWH(0, 0, 8, 12),
    ui.Paint()..color = const ui.Color(0xFF336699),
  );
  final image = await recorder.endRecording().toImage(8, 12);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

Future<ui.Image> _resolve(ImageProvider provider) {
  final done = Completer<ui.Image>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      if (!done.isCompleted) done.complete(info.image.clone());
      stream.removeListener(listener);
    },
    onError: (Object error, StackTrace? st) {
      if (!done.isCompleted) done.completeError(error, st);
      stream.removeListener(listener);
    },
  );
  stream.addListener(listener);
  return done.future;
}

class _Rig {
  _Rig(this.reply, {PublicHost host = PublicHost.tmdbImages}) {
    dio = Dio(BaseOptions(baseUrl: 'https://${host.host}'))
      ..httpClientAdapter = StubAdapter((o) {
        requests.add(o);
        return reply(o);
      })
      ..interceptors.add(
        LoggingInterceptor(
          AppLogger(sink: (_, m) => lines.add(m), minLevel: LogLevel.debug),
          publicHost: host,
        ),
      );
  }

  final ResponseBody Function(RequestOptions) reply;
  final requests = <RequestOptions>[];
  final lines = <String>[];
  late final Dio dio;
}

ResponseBody _image(Uint8List bytes, {String? type = 'image/png'}) =>
    ResponseBody.fromBytes(
      bytes,
      200,
      headers: {
        if (type != null) Headers.contentTypeHeader: [type],
      },
    );

void main() {
  group('PublicNetworkImage', () {
    testWidgets('loads and decodes an image from a public host', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final bytes = await _png();
        final rig = _Rig((_) => _image(bytes));
        final image = await _resolve(
          PublicNetworkImage(dio: rig.dio, uri: Uri.parse(_good)),
        );
        expect(image.width, 8);
        expect(rig.requests.single.uri.toString(), _good);
      });
    });

    testWidgets('sends nothing of a server: no key, header or cookie', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final bytes = await _png();
        final rig = _Rig((_) => _image(bytes));
        await _resolve(PublicNetworkImage(dio: rig.dio, uri: Uri.parse(_good)));
        final r = rig.requests.single;
        expect(
          r.headers.keys.map((k) => k.toLowerCase()),
          everyElement(isNot(anyOf('x-api-key', 'authorization', 'cookie'))),
        );
        expect(r.uri.hasQuery, isFalse);
        expect(r.responseType, ResponseType.bytes);
        // The existing size cap applies.
        expect(
          r.extra[maxResponseBytesKey],
          SecureNetworkImage.defaultMaxBytes,
        );
      });
    });

    group('non-image bytes are rejected', () {
      final cases = <String, (List<int>, String?)>{
        'html with an image content type': (
          '<html>login</html>'.codeUnits,
          'image/png',
        ),
        'svg': ('<svg xmlns="x"/>'.codeUnits, 'image/svg+xml'),
        'png bytes with an html content type': (
          [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0],
          'text/html',
        ),
        'png bytes with no content type': (
          [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0],
          null,
        ),
        'png bytes labelled json': (
          [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0],
          'application/json',
        ),
        'jpeg bytes labelled png': (_jpegBytes, 'image/png'),
        'png bytes labelled jpeg': (_pngBytes, 'image/jpeg'),
        'png bytes labelled webp': (_pngBytes, 'image/webp'),
        'webp bytes labelled png': (_webpBytes, 'image/png'),
        'gif bytes labelled webp': (_gifBytes, 'image/webp'),
        'png bytes labelled gif': (_pngBytes, 'image/gif'),
        'jpeg bytes with a non-standard jpg label': (_jpegBytes, 'image/jpg'),
        'an empty body': (<int>[], 'image/jpeg'),
        'json with an image content type': ('{"a":1}'.codeUnits, 'image/jpeg'),
      };
      for (final MapEntry(key: name, value: (bytes, type)) in cases.entries) {
        testWidgets(name, (tester) async {
          await tester.runAsync(() async {
            final rig = _Rig(
              (_) => _image(Uint8List.fromList(bytes), type: type),
            );
            await expectLater(
              _resolve(PublicNetworkImage(dio: rig.dio, uri: Uri.parse(_good))),
              throwsA(isA<FormatException>()),
            );
            // One closed, scrubber-safe log line says what happened.
            expect(
              rig.lines.where((l) => l.contains('rejected')),
              hasLength(1),
            );
            expect(rig.lines.join(), isNot(contains('image.tmdb.org')));
          });
        });
      }
    });

    group('publicImageMatches pairs each content type with its own bytes', () {
      bool ok(String? type, List<int> bytes) =>
          publicImageMatches(type, Uint8List.fromList(bytes));

      test('the right pair passes, with parameters and any case', () {
        expect(ok('image/png', _pngBytes), isTrue);
        expect(ok('image/jpeg', _jpegBytes), isTrue);
        expect(ok('image/webp', _webpBytes), isTrue);
        expect(ok('image/gif', _gifBytes), isTrue);
        expect(ok('IMAGE/PNG; charset=binary', _pngBytes), isTrue);
      });

      test('every other pair fails', () {
        final bytes = {
          'image/png': _pngBytes,
          'image/jpeg': _jpegBytes,
          'image/webp': _webpBytes,
          'image/gif': _gifBytes,
        };
        for (final MapEntry(key: type) in bytes.entries) {
          for (final MapEntry(key: other, value: data) in bytes.entries) {
            if (type == other) continue;
            expect(ok(type, data), isFalse, reason: '$type with $other bytes');
          }
        }
      });

      test('an unknown or missing type, or no bytes, fails', () {
        expect(ok(null, _pngBytes), isFalse);
        expect(ok('', _pngBytes), isFalse);
        expect(ok('image/svg+xml', _pngBytes), isFalse);
        expect(ok('image/png', const []), isFalse);
      });
    });

    testWidgets('an address off the host list is never requested', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final rig = _Rig((_) => _image(Uint8List(0)));
        for (final u in [
          'https://example.invalid/t/p/w500/a.jpg',
          'http://image.tmdb.org/t/p/w500/a.jpg',
          'https://image.tmdb.org/t/p/w500/a.jpg?api_key=1',
          'https://api.themoviedb.org/3/movie/1',
          'https://image.tmdb.org/t/p/w500/a.svg',
        ]) {
          await expectLater(
            _resolve(PublicNetworkImage(dio: rig.dio, uri: Uri.parse(u))),
            throwsA(isA<FormatException>()),
            reason: u,
          );
        }
        expect(rig.requests, isEmpty);
      });
    });

    testWidgets('an HTTP error status fails the load', (tester) async {
      await tester.runAsync(() async {
        final rig = _Rig((_) => ResponseBody.fromString('', 404));
        await expectLater(
          _resolve(PublicNetworkImage(dio: rig.dio, uri: Uri.parse(_good))),
          throwsA(isA<DioException>()),
        );
        expect(rig.lines.single, startsWith('public tmdb_images GET '));
      });
    });

    test('toString does not name the file', () {
      final p = PublicNetworkImage(dio: Dio(), uri: Uri.parse(_good));
      expect(p.toString(), isNot(contains('abc_DEF')));
    });

    test('equality is by client and address', () {
      final dio = Dio();
      final u = Uri.parse(_good);
      expect(
        PublicNetworkImage(dio: dio, uri: u),
        PublicNetworkImage(dio: dio, uri: u),
      );
      expect(
        PublicNetworkImage(dio: dio, uri: u),
        isNot(PublicNetworkImage(dio: Dio(), uri: u)),
      );
    });
  });

  group('artworkImage chooses where to load from', () {
    final server = Dio(BaseOptions(baseUrl: 'https://radarr.example'));
    final pub = PublicArtwork(dio: Dio(), uri: Uri.parse(_good));
    Uri proxy(String f) =>
        Uri.parse('https://radarr.example/MediaCoverProxy/$_hash/$f');
    final own = Uri.parse(
      'https://radarr.example/api/v3/mediacover/7/poster.jpg',
    );

    test('proxy-only artwork goes public when the source offers it', () {
      expect(
        artworkImage(dio: server, uri: proxy('a.jpg'), publicArtwork: pub),
        isA<PublicNetworkImage>(),
      );
      expect(
        artworkImage(
          dio: server,
          uri: proxy('a.jpg'),
          fallbackUris: [proxy('b.jpg')],
          publicArtwork: pub,
        ),
        isA<PublicNetworkImage>(),
      );
    });

    test('anything the server can serve itself stays on the server', () {
      expect(
        artworkImage(dio: server, uri: own, publicArtwork: pub),
        isA<SecureNetworkImage>(),
      );
      expect(
        artworkImage(
          dio: server,
          uri: proxy('a.jpg'),
          fallbackUris: [own],
          publicArtwork: pub,
        ),
        isA<SecureNetworkImage>(),
      );
    });

    test('with no public source nothing is public', () {
      expect(
        artworkImage(dio: server, uri: proxy('a.jpg')),
        isA<SecureNetworkImage>(),
      );
    });
  });

  group('PublicArtworkSource', () {
    ArrImage poster(String? remote, {String? url}) => ArrImage(
      type: ArrImageType.poster,
      url: url ?? '/MediaCoverProxy/$_hash/a.jpg',
      remoteUrl: remote,
    );

    test('asks for a client of the right host, and only then', () {
      final asked = <PublicHost>[];
      final source = PublicArtworkSource((h) {
        asked.add(h);
        return Dio();
      });
      expect(asked, isEmpty);
      final a = source.forImages([poster(_good)], ArrImageType.poster)!;
      expect(a.uri.toString(), _good);
      expect(asked, [PublicHost.tmdbImages]);
    });

    test('an unusable remote URL asks for no client at all', () {
      final asked = <PublicHost>[];
      final source = PublicArtworkSource((h) {
        asked.add(h);
        return Dio();
      });
      for (final remote in [
        null,
        'https://example.invalid/t/p/w500/a.jpg',
        'http://image.tmdb.org/t/p/w500/a.jpg',
      ]) {
        expect(source.forImages([poster(remote)], ArrImageType.poster), isNull);
      }
      // A library image (served by the server) is not eligible either.
      expect(
        source.forImages([
          poster(_good, url: '/MediaCover/7/poster.jpg'),
        ], ArrImageType.poster),
        isNull,
      );
      expect(asked, isEmpty);
    });
  });
}
