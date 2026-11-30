// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:arr_api/arr_api.dart';
import 'package:core/core.dart';
import 'package:test/test.dart';

ArrImage _img(
  ArrImageType type, {
  String? url = '/MediaCoverProxy/abc/p.jpg',
  String? remote,
}) => ArrImage(type: type, url: url, remoteUrl: remote);

const _good = 'https://image.tmdb.org/t/p/original/abc_DEF-1.jpg';

void main() {
  group('ArrImage.remoteUrl', () {
    test('is read from the server JSON and kept', () {
      final i = ArrImage.fromJson({
        'coverType': 'poster',
        'url': '/MediaCoverProxy/abc/p.jpg',
        'remoteUrl': _good,
      });
      expect(i.remoteUrl, _good);
      expect(i.type, ArrImageType.poster);
    });

    test('is optional and not part of equality (it is not cached)', () {
      final a = ArrImage.fromJson({'coverType': 'poster', 'url': '/x.jpg'});
      expect(a.remoteUrl, isNull);
      final b = _img(ArrImageType.poster, remote: _good);
      expect(b, _img(ArrImageType.poster));
      expect(b.hashCode, _img(ArrImageType.poster).hashCode);
    });

    test('is never written to the cache format', () {
      final json = _img(ArrImageType.poster, remote: _good).toJson();
      expect(json.containsKey('remoteUrl'), isFalse);
      expect(
        json.values.whereType<String>().any((v) => v.contains('tmdb')),
        isFalse,
      );
    });

    test('headshot is a known cover type', () {
      expect(
        ArrImage.fromJson({'coverType': 'headshot'}).type,
        ArrImageType.headshot,
      );
    });
  });

  group('publicArtworkUriFor', () {
    test('a proxy image with a metadata-host remote URL gives that URL', () {
      final u = publicArtworkUriFor([
        _img(ArrImageType.poster, remote: _good),
      ], ArrImageType.poster);
      // `original` is fetched as a sized variant (see the sizes group).
      expect(u, Uri.parse('https://image.tmdb.org/t/p/w500/abc_DEF-1.jpg'));
    });

    test('headshots work the same way', () {
      expect(
        publicArtworkUriFor([
          _img(ArrImageType.headshot, remote: _good),
        ], ArrImageType.headshot),
        isNotNull,
      );
    });

    test('an image the server serves itself never goes public', () {
      for (final url in [
        '/MediaCover/7/poster.jpg',
        '/radarr/MediaCover/7/poster-500.jpg',
        '/api/v3/mediacover/7/poster.jpg',
        null,
        '',
      ]) {
        expect(
          publicArtworkUriFor([
            _img(ArrImageType.poster, url: url, remote: _good),
          ], ArrImageType.poster),
          isNull,
          reason: '$url',
        );
      }
    });

    test('a prefixed proxy route counts as a proxy route', () {
      expect(
        publicArtworkUriFor([
          _img(
            ArrImageType.poster,
            url: '/tv/MediaCoverProxy/${'a' * 64}/f.jpg',
            remote: _good,
          ),
        ], ArrImageType.poster),
        isNotNull,
      );
    });

    test('a server-supplied URL off the host list is ignored', () {
      for (final remote in [
        null,
        '',
        'https://example.invalid/t/p/original/a.jpg',
        'http://image.tmdb.org/t/p/original/a.jpg',
        'https://image.tmdb.org/t/p/original/a.jpg?x=1',
        'https://user@image.tmdb.org/t/p/original/a.jpg',
        'https://api.themoviedb.org/3/movie/1',
        'https://image.tmdb.org/t/p/original/a.svg',
      ]) {
        expect(
          publicArtworkUriFor([
            _img(ArrImageType.poster, remote: remote),
          ], ArrImageType.poster),
          isNull,
          reason: '$remote',
        );
      }
    });

    test('a poster never falls back to another cover type', () {
      final images = [
        _img(
          ArrImageType.fanart,
          remote: 'https://image.tmdb.org/t/p/w780/f.jpg',
        ),
        _img(
          ArrImageType.banner,
          remote: 'https://image.tmdb.org/t/p/w780/b.jpg',
        ),
        _img(
          ArrImageType.cover,
          remote: 'https://image.tmdb.org/t/p/w500/c.jpg',
        ),
      ];
      // No poster entry at all: the placeholder shows, not a wide image.
      expect(publicArtworkUriFor(images, ArrImageType.poster), isNull);
      expect(publicArtworkUriFor(images, ArrImageType.headshot), isNull);
    });

    test('a poster whose own remote URL is rejected shows the placeholder', () {
      final images = [
        _img(ArrImageType.poster, remote: 'https://example.invalid/a.jpg'),
        _img(
          ArrImageType.banner,
          remote: 'https://image.tmdb.org/t/p/w780/b.jpg',
        ),
        _img(
          ArrImageType.fanart,
          remote: 'https://image.tmdb.org/t/p/w780/f.jpg',
        ),
      ];
      expect(publicArtworkUriFor(images, ArrImageType.poster), isNull);
      // Each type still finds its own.
      expect(
        publicArtworkUriFor(images, ArrImageType.banner)!.pathSegments.last,
        'b.jpg',
      );
      expect(
        publicArtworkUriFor(images, ArrImageType.fanart)!.pathSegments.last,
        'f.jpg',
      );
    });

    group('sizes (TMDB Image Basics: /t/p/{size}/{file})', () {
      Uri? of(ArrImageType type, String remote) =>
          publicArtworkUriFor([_img(type, remote: remote)], type);

      for (final (type, size) in [
        (ArrImageType.poster, 'w500'),
        (ArrImageType.cover, 'w500'),
        (ArrImageType.fanart, 'w780'),
        (ArrImageType.banner, 'w780'),
        (ArrImageType.headshot, 'w185'),
      ]) {
        test('an original ${type.name} is fetched as $size', () {
          expect(
            of(type, 'https://image.tmdb.org/t/p/original/Ab_c-9.jpg'),
            Uri.parse('https://image.tmdb.org/t/p/$size/Ab_c-9.jpg'),
          );
        });
      }

      test('the file path is unchanged, whatever its extension', () {
        for (final ext in ['jpg', 'jpeg', 'png', 'webp']) {
          expect(
            of(
              ArrImageType.poster,
              'https://image.tmdb.org/t/p/original/f_1-A.$ext',
            )!.pathSegments.last,
            'f_1-A.$ext',
          );
        }
      });

      test('an already sized image is left as the server sent it', () {
        expect(
          of(ArrImageType.poster, 'https://image.tmdb.org/t/p/w342/a.jpg'),
          Uri.parse('https://image.tmdb.org/t/p/w342/a.jpg'),
        );
      });

      test('other hosts are never rewritten', () {
        const tvdb = 'https://artworks.thetvdb.com/banners/original/a.jpg';
        expect(of(ArrImageType.poster, tvdb), Uri.parse(tvdb));
        const tvdb2 = 'https://artworks.thetvdb.com/banners/posters/a.jpg';
        expect(of(ArrImageType.fanart, tvdb2), Uri.parse(tvdb2));
      });

      test('an SVG is still rejected, never rewritten', () {
        expect(
          of(ArrImageType.poster, 'https://image.tmdb.org/t/p/original/a.svg'),
          isNull,
        );
      });
    });

    test('only the image hosts are ever returned', () {
      final u = publicArtworkUriFor([
        _img(ArrImageType.poster, remote: _good),
      ], ArrImageType.poster)!;
      expect(MetadataHosts.imageUri(u.toString()), u);
    });
  });
}
