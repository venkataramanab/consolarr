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
      expect(u, Uri.parse(_good));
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

    test('a missing poster falls back like the server route does', () {
      final images = [
        _img(
          ArrImageType.fanart,
          remote: 'https://image.tmdb.org/t/p/w780/f.jpg',
        ),
        _img(
          ArrImageType.banner,
          remote: 'https://image.tmdb.org/t/p/w780/b.jpg',
        ),
      ];
      expect(
        publicArtworkUriFor(images, ArrImageType.poster)!.pathSegments.last,
        'b.jpg',
      );
      // Other types do not fall back.
      expect(publicArtworkUriFor(images, ArrImageType.headshot), isNull);
    });

    test('only the image hosts are ever returned', () {
      final u = publicArtworkUriFor([
        _img(ArrImageType.poster, remote: _good),
      ], ArrImageType.poster)!;
      expect(MetadataHosts.imageUri(u.toString()), u);
    });
  });
}
