// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:consolarr/src/metadata/tmdb_client.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:test_harness/test_harness.dart';

/// Built at run time: a literal would look like a real token to scanners.
String _canary() => 'tk${'q7' * 22}-${DateTime.now().microsecond}';

Future<T> _inline<T>(T Function() f) async => f();

({TmdbClient client, List<RequestOptions> seen}) _make(
  ResponseBody Function(RequestOptions) answer, {
  String? token,
}) {
  final seen = <RequestOptions>[];
  final dio = Dio(BaseOptions(baseUrl: 'https://${MetadataHosts.tmdbApi}'))
    ..httpClientAdapter = StubAdapter((o) {
      seen.add(o);
      return answer(o);
    });
  return (
    client: TmdbClient(dio: dio, readToken: () async => token, runner: _inline),
    seen: seen,
  );
}

ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

void main() {
  group('the token', () {
    test('goes only in the Authorization header', () async {
      final t = _canary();
      final h = _make((_) => _json({'success': true}), token: t);
      final r = await h.client.validateToken();
      expect(r.isOk, isTrue);
      final o = h.seen.single;
      expect(o.headers['Authorization'], 'Bearer $t');
      expect(o.uri.toString(), isNot(contains(t)));
      expect(o.uri.host, MetadataHosts.tmdbApi);
      expect(o.uri.path, '/3/authentication');
      expect(o.uri.hasQuery, isFalse);
      expect(o.method, 'GET');
      expect(o.data, isNull);
    });

    test('no token (or an unsafe one) makes no request at all', () async {
      for (final token in <String?>[
        null,
        '',
        'short',
        '${_canary()}\r\nX: 1',
      ]) {
        final h = _make((_) => _json({'success': true}), token: token);
        final r = await h.client.tvCast(1399);
        expect(r.failure, TmdbFailure.rejected);
        expect(h.seen, isEmpty);
      }
    });

    test('a value being tested is used instead of the saved one', () async {
      final saved = _canary();
      final typed = '${_canary()}zz';
      final h = _make((_) => _json({'success': true}), token: saved);
      await h.client.validateToken(token: typed);
      expect(h.seen.single.headers['Authorization'], 'Bearer $typed');
    });

    test('a failing secret store reads as rejected, no request', () async {
      final seen = <RequestOptions>[];
      final dio = Dio(BaseOptions(baseUrl: 'https://${MetadataHosts.tmdbApi}'))
        ..httpClientAdapter = StubAdapter((o) {
          seen.add(o);
          return _json({});
        });
      final client = TmdbClient(
        dio: dio,
        readToken: () async => throw StateError('keystore'),
        runner: _inline,
      );
      expect((await client.validateToken()).failure, TmdbFailure.rejected);
      expect(seen, isEmpty);
    });
  });

  group('failures are closed', () {
    test('401 is rejected, anything else is unavailable', () async {
      final t = _canary();
      expect(
        (await _make(
          (_) => _json({}, 401),
          token: t,
        ).client.validateToken()).failure,
        TmdbFailure.rejected,
      );
      for (final status in [403, 404, 429, 500]) {
        expect(
          (await _make(
            (_) => _json({}, status),
            token: t,
          ).client.validateToken()).failure,
          TmdbFailure.unavailable,
          reason: '$status',
        );
      }
    });

    test('a damaged or unexpected body is unavailable, not a crash', () async {
      final t = _canary();
      ResponseBody text(String s) => ResponseBody.fromString(s, 200);
      expect(
        (await _make((_) => text('not json'), token: t).client.tvCast(1))
            .failure,
        TmdbFailure.unavailable,
      );
      expect(
        (await _make(
          (_) => _json({'success': false}),
          token: t,
        ).client.validateToken()).failure,
        TmdbFailure.unavailable,
      );
      expect(
        (await _make((_) => _json([1, 2]), token: t).client.tvCast(1)).failure,
        TmdbFailure.unavailable,
      );
    });

    test('a network failure is unavailable and carries no detail', () async {
      final t = _canary();
      final h = _make(
        (o) => throw DioException(
          requestOptions: o,
          type: DioExceptionType.connectionError,
        ),
        token: t,
      );
      final r = await h.client.validateToken();
      expect(r.failure, TmdbFailure.unavailable);
      expect(r.toString(), isNot(contains(t)));
    });
  });

  group('series lookups', () {
    test('find maps a TVDB id to the first TMDB tv id', () async {
      final h = _make(
        (_) => _json({
          'tv_results': [
            {'id': 1399, 'name': 'x'},
            {'id': 5},
          ],
        }),
        token: _canary(),
      );
      final r = await h.client.tvIdForTvdb(121361);
      expect(r.value, 1399);
      final o = h.seen.single;
      expect(o.uri.path, '/3/find/121361');
      expect(o.uri.queryParameters, {'external_source': 'tvdb_id'});
    });

    test('find with no tv result is ok and null', () async {
      final h = _make(
        (_) => _json({'tv_results': <Object>[]}),
        token: _canary(),
      );
      final r = await h.client.tvIdForTvdb(1);
      expect(r.isOk, isTrue);
      expect(r.value, isNull);
    });

    test('an id that cannot exist makes no request', () async {
      final h = _make((_) => _json({}), token: _canary());
      expect((await h.client.tvIdForTvdb(0)).value, isNull);
      expect((await h.client.tvCast(-1)).value, isEmpty);
      expect((await h.client.tvTrailerKey(0)).value, isNull);
      expect(h.seen, isEmpty);
    });

    test(
      'cast keeps names, characters and validated photo addresses',
      () async {
        final h = _make(
          (_) => _json({
            'cast': [
              {
                'name': ' Peter Dinklage ',
                'character': 'Tyrion',
                'profile_path': '/lRsRgnksAhBRXwAB68MFjmTtLrk.jpg',
              },
              // No usable photo path: the member stays, without a photo.
              {
                'name': 'No Photo',
                'profile_path': 'https://evil.example/x.jpg',
              },
              {'name': '   '},
              {'character': 'nameless'},
              'junk',
            ],
          }),
          token: _canary(),
        );
        final r = await h.client.tvCast(1399);
        expect(h.seen.single.uri.path, '/3/tv/1399/credits');
        expect(r.value, [
          TmdbCastMember(
            name: 'Peter Dinklage',
            character: 'Tyrion',
            photo: Uri.parse(
              'https://image.tmdb.org/t/p/w185/lRsRgnksAhBRXwAB68MFjmTtLrk.jpg',
            ),
          ),
          const TmdbCastMember(name: 'No Photo'),
        ]);
      },
    );

    test('cast is capped', () async {
      final h = _make(
        (_) => _json({
          'cast': [
            for (var i = 0; i < 100; i++) {'name': 'P$i'},
          ],
        }),
        token: _canary(),
      );
      expect((await h.client.tvCast(1)).value, hasLength(tmdbMaxCast));
    });

    test('the trailer is the official YouTube one, else the first', () async {
      Map<String, Object?> v(
        String key, {
        String type = 'Trailer',
        String site = 'YouTube',
        bool official = false,
      }) => {'key': key, 'type': type, 'site': site, 'official': official};
      Future<String?> pick(List<Object> results) async => (await _make(
        (_) => _json({'results': results}),
        token: _canary(),
      ).client.tvTrailerKey(1)).value;
      expect(
        await pick([v('AAAAAAAA'), v('BBBBBBBB', official: true)]),
        'BBBBBBBB',
      );
      expect(await pick([v('AAAAAAAA'), v('CCCCCCCC')]), 'AAAAAAAA');
      expect(await pick([v('AAAAAAAA', type: 'Teaser')]), isNull);
      expect(await pick([v('AAAAAAAA', site: 'Vimeo')]), isNull);
      expect(await pick([v('bad key/..')]), isNull);
      expect(await pick(const []), isNull);
    });
  });
}
