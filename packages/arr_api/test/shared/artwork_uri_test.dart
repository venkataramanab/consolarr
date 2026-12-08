// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:arr_api/arr_api.dart';
import 'package:test/test.dart';

import '../support/fake_adapter.dart';

RadarrClient _client(String base) => RadarrClient(
  dio: dioWith(FakeAdapter.fixed('[]'), base: base),
  parseRunner: <T>(T Function() c) async => c(),
);

ArrImage _img(ArrImageType type, String? url) => ArrImage(type: type, url: url);

void main() {
  group('artworkUriFor URL shapes', () {
    final c = _client('https://radarr.example');

    test('plain MediaCover path', () {
      final u = c.artworkUriFor([
        _img(ArrImageType.poster, '/MediaCover/7/poster.jpg'),
      ], ArrImageType.poster)!;
      expect(
        u.toString(),
        'https://radarr.example/api/v3/mediacover/7/poster.jpg',
      );
    });

    test('keeps the ?h= and ?lastWrite= cache-busting queries', () {
      final h = c.artworkUriFor([
        _img(ArrImageType.poster, '/MediaCover/7/poster.jpg?h=${'ab' * 10}'),
      ], ArrImageType.poster)!;
      expect(h.path, '/api/v3/mediacover/7/poster.jpg');
      expect(h.queryParameters, {'h': 'ab' * 10});
      final w = c.artworkUriFor([
        _img(
          ArrImageType.poster,
          '/MediaCover/7/poster-500.jpg?lastWrite=638000000000000000',
        ),
      ], ArrImageType.poster)!;
      expect(w.path, '/api/v3/mediacover/7/poster-500.jpg');
      expect(w.queryParameters, {'lastWrite': '638000000000000000'});
    });

    test('lookup results use /MediaCoverProxy/<hash>/<file>', () {
      final hash = 'ab' * 32;
      final u = c.artworkUriFor([
        _img(ArrImageType.poster, '/MediaCoverProxy/$hash/f1a2b3c4.jpg'),
      ], ArrImageType.poster)!;
      expect(u.path, '/MediaCoverProxy/$hash/f1a2b3c4.jpg');
      expect(u.host, 'radarr.example');
    });

    test('a urlBase the server already put in the URL is not doubled', () {
      final nested = _client('https://radarr.example/media/radarr');
      final already = nested.artworkUriFor([
        _img(
          ArrImageType.poster,
          '/media/radarr/MediaCover/7/poster.jpg?h=abc',
        ),
      ], ArrImageType.poster)!;
      expect(already.path, '/media/radarr/api/v3/mediacover/7/poster.jpg');
      final bare = nested.artworkUriFor([
        _img(ArrImageType.poster, '/MediaCover/7/poster.jpg'),
      ], ArrImageType.poster)!;
      expect(bare.path, '/media/radarr/api/v3/mediacover/7/poster.jpg');
      // A prefix that merely starts the same is a different path.
      final lookalike = nested.artworkUriFor([
        _img(ArrImageType.poster, '/media/radarrx/MediaCover/7/poster.jpg'),
      ], ArrImageType.poster)!;
      expect(
        lookalike.path,
        '/media/radarr/media/radarrx/MediaCover/7/poster.jpg',
      );
    });

    test('the last MediaCover tail maps, whatever sits before it', () {
      Uri? map(String base, String url) => _client(base)
          .artworkUriFor([_img(ArrImageType.poster, url)], ArrImageType.poster);
      // The client's path prefix is itself `/MediaCover`, the server's
      // urlBase is empty.
      expect(
        map(
          'https://radarr.example/MediaCover',
          '/MediaCover/1/poster.jpg',
        )!.path,
        '/api/v3/mediacover/1/poster.jpg',
      );
      // A urlBase that is doubled in the URL keeps both copies.
      expect(
        map(
          'https://radarr.example/radarr',
          '/radarr/radarr/MediaCover/1/poster.jpg?h=x',
        )!,
        Uri.parse(
          'https://radarr.example/radarr/radarr/api/v3/mediacover/1/poster.jpg?h=x',
        ),
      );
      // Matched case-insensitively.
      expect(
        map('https://radarr.example', '/mediacover/2/poster.jpg')!.path,
        '/api/v3/mediacover/2/poster.jpg',
      );
    });

    test(
      'a MediaCover segment without exactly two segments after it stays',
      () {
        final c = _client('https://radarr.example');
        for (final url in [
          '/MediaCover/1',
          '/MediaCover/1/sub/poster.jpg',
          '/MediaCover/poster.jpg/',
          '/MediaCover',
        ]) {
          final u = c.artworkUriFor([
            _img(ArrImageType.poster, url),
          ], ArrImageType.poster)!;
          expect(u.path, url, reason: url);
        }
      },
    );

    test('never an absolute URL, a scheme-relative one or a secret query', () {
      for (final bad in [
        'https://image.tmdb.example/p.jpg',
        '//image.tmdb.example/p.jpg',
        'MediaCover/7/poster.jpg',
      ]) {
        expect(
          c.artworkUriFor([
            _img(ArrImageType.poster, bad),
          ], ArrImageType.poster),
          isNull,
          reason: bad,
        );
      }
      final u = c.artworkUriFor([
        _img(
          ArrImageType.poster,
          '/MediaCover/7/poster.jpg?apikey=k&h=x&token=t',
        ),
      ], ArrImageType.poster)!;
      expect(u.queryParameters, {'h': 'x'});
    });
  });

  group('poster fallback chain', () {
    final c = _client('https://radarr.example');
    final poster = _img(ArrImageType.poster, '/MediaCover/1/poster.jpg');
    final cover = _img(ArrImageType.cover, '/MediaCover/1/cover.jpg');
    final banner = _img(ArrImageType.banner, '/MediaCover/1/banner.jpg');
    final fanart = _img(ArrImageType.fanart, '/MediaCover/1/fanart.jpg');

    String? poster0(List<ArrImage> images) =>
        c.artworkUriFor(images, ArrImageType.poster)?.path;

    test('a poster always wins', () {
      expect(
        poster0([fanart, banner, cover, poster]),
        '/api/v3/mediacover/1/poster.jpg',
      );
    });

    test('without a poster: cover, then banner, then fanart', () {
      expect(
        poster0([fanart, banner, cover]),
        '/api/v3/mediacover/1/cover.jpg',
      );
      expect(poster0([fanart, banner]), '/api/v3/mediacover/1/banner.jpg');
      expect(poster0([fanart]), '/api/v3/mediacover/1/fanart.jpg');
      expect(poster0(const []), isNull);
    });

    test('a poster without a usable url falls through to the next type', () {
      final empty = _img(ArrImageType.poster, '');
      final remote = _img(ArrImageType.poster, 'https://other.example/p.jpg');
      expect(poster0([empty, remote, cover]), '/api/v3/mediacover/1/cover.jpg');
      expect(
        poster0([_img(ArrImageType.poster, null), fanart]),
        '/api/v3/mediacover/1/fanart.jpg',
      );
    });

    test('other types do not fall back', () {
      expect(c.artworkUriFor([poster, banner], ArrImageType.fanart), isNull);
      expect(c.artworkUriFor([poster], ArrImageType.banner), isNull);
    });

    test('the cover type parses and round-trips', () {
      final parsed = ArrImage.fromJson({
        'coverType': 'cover',
        'url': '/MediaCover/1/cover.jpg',
      });
      expect(parsed.type, ArrImageType.cover);
      expect(ArrImage.fromJson(parsed.toJson()), parsed);
    });
  });

  group('API-key route mapping', () {
    ArrImage poster(String url) => _img(ArrImageType.poster, url);

    SonarrClient sonarr(String base) => SonarrClient(
      dio: dioWith(FakeAdapter.fixed('[]'), base: base),
      parseRunner: <T>(T Function() c) async => c(),
    );

    test('Radarr and Sonarr both map the UI route to api/v3/mediacover', () {
      for (final c in [
        _client('https://a.example'),
        sonarr('https://a.example'),
      ]) {
        final u = c.artworkUriFor([
          poster('/MediaCover/12/poster-500.jpg?lastWrite=1'),
        ], ArrImageType.poster)!;
        expect(u.path, '/api/v3/mediacover/12/poster-500.jpg');
        expect(u.query, 'lastWrite=1');
        expect(u.host, 'a.example');
      }
    });

    test('a url base is kept, whether the server put it in the url or not', () {
      for (final c in [
        _client('https://a.example/tv'),
        sonarr('https://a.example/tv'),
      ]) {
        for (final raw in [
          '/tv/MediaCover/3/fanart.jpg',
          '/MediaCover/3/fanart.jpg',
        ]) {
          expect(
            c.artworkUriFor([
              _img(ArrImageType.fanart, raw),
            ], ArrImageType.fanart)!.path,
            '/tv/api/v3/mediacover/3/fanart.jpg',
            reason: raw,
          );
        }
      }
    });

    test('a url already on the API route is left alone', () {
      final u = _client('https://a.example').artworkUriFor([
        poster('/api/v3/mediacover/3/poster.jpg'),
      ], ArrImageType.poster)!;
      expect(u.path, '/api/v3/mediacover/3/poster.jpg');
    });

    test('the cache buster query survives, secret-looking params do not', () {
      final u = _client('https://a.example').artworkUriFor([
        poster('/MediaCover/3/poster.jpg?h=abc&apikey=x'),
      ], ArrImageType.poster)!;
      expect(u.queryParameters, {'h': 'abc'});
    });

    test('proxy urls are recognised, nothing else is', () {
      bool proxy(String s) => isMediaCoverProxyUri(Uri.parse(s));
      expect(
        proxy('https://a.example/MediaCoverProxy/${'a' * 8}/x.jpg'),
        isTrue,
      );
      expect(
        proxy('https://a.example/tv/MediaCoverProxy/${'a' * 8}/x.jpg'),
        isTrue,
      );
      expect(
        proxy('https://a.example/api/v3/mediacover/1/poster.jpg'),
        isFalse,
      );
      expect(proxy('https://a.example/MediaCover/1/poster.jpg'), isFalse);
    });
  });

  group('posterSizeVariantUri', () {
    test('swaps the file for the 500 pixel variant and drops the query', () {
      final u = Uri.parse(
        'https://radarr.example/p/api/v3/mediacover/7/poster.jpg?h=abc',
      );
      expect(
        posterSizeVariantUri(u, 500)!.toString(),
        'https://radarr.example/p/api/v3/mediacover/7/poster-500.jpg',
      );
      expect(
        posterSizeVariantUri(u, 250)!.path,
        '/p/api/v3/mediacover/7/poster-250.jpg',
      );
    });

    test('only for a plain poster file of the served cover tree', () {
      for (final s in [
        'https://radarr.example/api/v3/mediacover/7/poster-500.jpg',
        'https://radarr.example/api/v3/mediacover/7/fanart.jpg',
        'https://radarr.example/MediaCoverProxy/${'a' * 64}/x.jpg',
      ]) {
        expect(posterSizeVariantUri(Uri.parse(s), 500), isNull, reason: s);
      }
      expect(
        posterSizeVariantUri(
          Uri.parse('https://radarr.example/api/v3/mediacover/7/poster.jpg'),
          300,
        ),
        isNull,
      );
    });
  });

  group('posterUriFor (history and other embedded media)', () {
    // Embedded media of a history record keeps the metadata source's absolute
    // address; only the server's own API route may be requested for it.
    final remoteOnly = [
      _img(ArrImageType.poster, 'https://img.example/t/p/original/a.jpg'),
      _img(ArrImageType.fanart, 'http://img.invalid/f.jpg'),
    ];

    test('remote-only images give the API route of the id', () {
      final u = _client('https://radarr.example').posterUriFor(remoteOnly, 41)!;
      expect(
        u.toString(),
        'https://radarr.example/api/v3/mediacover/41/poster.jpg',
      );
    });

    test('a server-relative poster keeps its own mapping', () {
      final u = _client('https://radarr.example').posterUriFor([
        _img(ArrImageType.poster, '/MediaCover/41/poster.jpg?lastWrite=1'),
      ], 99)!;
      expect(u.path, '/api/v3/mediacover/41/poster.jpg');
      expect(u.queryParameters, {'lastWrite': '1'});
    });

    test('no image entries at all gives null, whatever the id', () {
      final c = _client('https://radarr.example');
      expect(c.posterUriFor(const [], 41), isNull);
      expect(c.posterUriFor([_img(ArrImageType.headshot, 'x')], 41), isNull);
      expect(c.posterUriFor([_img(ArrImageType.unknown, null)], 41), isNull);
    });

    test('the first present type decides: poster, cover, banner, fanart', () {
      final c = _client('https://radarr.example');
      String? route(List<ArrImage> images) => c.posterUriFor(images, 41)?.path;
      expect(
        route([
          _img(ArrImageType.fanart, 'https://img.example/f.jpg'),
          _img(ArrImageType.banner, 'https://img.example/b.jpg'),
        ]),
        '/api/v3/mediacover/41/banner.jpg',
      );
      expect(
        route([_img(ArrImageType.fanart, 'https://img.example/f.jpg')]),
        '/api/v3/mediacover/41/fanart.jpg',
      );
      expect(
        route([
          _img(ArrImageType.banner, 'https://img.example/b.jpg'),
          _img(ArrImageType.cover, 'https://img.example/c.jpg'),
        ]),
        '/api/v3/mediacover/41/cover.jpg',
      );
      expect(
        route([
          _img(ArrImageType.fanart, 'https://img.example/f.jpg'),
          _img(ArrImageType.poster, null),
        ]),
        '/api/v3/mediacover/41/poster.jpg',
      );
    });

    test('a server-relative fanart is mapped, an absolute poster is not', () {
      final u = _client('https://radarr.example').posterUriFor([
        _img(ArrImageType.poster, 'https://img.example/p.jpg'),
        _img(ArrImageType.fanart, '/MediaCover/41/fanart.jpg?lastWrite=1'),
      ], 99)!;
      expect(u.path, '/api/v3/mediacover/41/fanart.jpg');
      expect(u.host, 'radarr.example');
    });

    test('no usable id and no relative image gives null', () {
      final c = _client('https://radarr.example');
      expect(c.posterUriFor(remoteOnly, null), isNull);
      expect(c.posterUriFor(remoteOnly, 0), isNull);
      expect(c.posterUriFor(remoteOnly, -3), isNull);
      expect(c.posterUriFor(const [], null), isNull);
    });

    test('the base path prefix is honoured, never doubled', () {
      final u = _client('https://nas.example/radarr/')
          .posterUriFor(remoteOnly, 5)!;
      expect(u.path, '/radarr/api/v3/mediacover/5/poster.jpg');
    });

    test('never an absolute or foreign host, never a credential', () {
      final u = _client('https://radarr.example:7878')
          .posterUriFor(remoteOnly, 41)!;
      expect(u.host, 'radarr.example');
      expect(u.port, 7878);
      expect(u.hasQuery, isFalse);
      expect(u.userInfo, isEmpty);
    });
  });
}
