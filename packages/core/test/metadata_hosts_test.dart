// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  group('PublicHost', () {
    test('is the closed list of three hosts, no duplicates', () {
      expect(PublicHost.values.map((h) => h.host), MetadataHosts.all);
      expect(MetadataHosts.all.toSet(), hasLength(3));
      expect(MetadataHosts.all, [
        'api.themoviedb.org',
        'image.tmdb.org',
        'artworks.thetvdb.com',
      ]);
    });

    test('codes are snake_case with no dot, slash or colon (log safe)', () {
      for (final h in PublicHost.values) {
        expect(h.code, matches(RegExp(r'^[a-z]+(_[a-z]+)*$')));
      }
    });

    test('is disjoint from the tap-only external hosts', () {
      expect(
        ExternalHosts.all.toSet().intersection(MetadataHosts.all.toSet()),
        isEmpty,
      );
    });

    test('byHostName is exact (case-insensitive), never a suffix match', () {
      expect(PublicHost.byHostName('Image.TMDB.org'), PublicHost.tmdbImages);
      expect(PublicHost.byHostName('evil-image.tmdb.org'), isNull);
      expect(PublicHost.byHostName('image.tmdb.org.example'), isNull);
      expect(PublicHost.byHostName('tmdb.org'), isNull);
      expect(PublicHost.byHostName(''), isNull);
    });

    test('only the API host is not an image host', () {
      expect(PublicHost.tmdbApi.servesImages, isFalse);
      expect(PublicHost.tmdbImages.servesImages, isTrue);
      expect(PublicHost.tvdbArtwork.servesImages, isTrue);
    });
  });

  group('MetadataHosts.imageUri', () {
    Uri? ok(String s) => MetadataHosts.imageUri(s);

    test('accepts the documented image URL form', () {
      expect(
        ok('https://image.tmdb.org/t/p/w500/1E5baAaEse26fej7uHcjOgEE2t2.jpg'),
        Uri.parse(
          'https://image.tmdb.org/t/p/w500/1E5baAaEse26fej7uHcjOgEE2t2.jpg',
        ),
      );
      expect(ok('https://image.tmdb.org/t/p/original/a_b-c.png'), isNotNull);
      expect(ok('https://image.tmdb.org/t/p/h632/x.webp'), isNotNull);
      expect(ok('https://IMAGE.tmdb.org:443/t/p/w92/x.jpg'), isNotNull);
    });

    test('accepts a plausible artwork-host path', () {
      expect(
        ok('https://artworks.thetvdb.com/banners/posters/1-1.jpg'),
        isNotNull,
      );
    });

    test('rejects other hosts, lookalikes and the API host', () {
      for (final s in [
        'https://api.themoviedb.org/3/movie/1',
        'https://example.invalid/t/p/w500/x.jpg',
        'https://image.tmdb.org.example/t/p/w500/x.jpg',
        'https://evil.image.tmdb.org/t/p/w500/x.jpg',
        'https://tmdb.org/t/p/w500/x.jpg',
        'https://image.tmdb.org@example.invalid/t/p/w500/x.jpg',
        'https://user:pw@image.tmdb.org/t/p/w500/x.jpg',
      ]) {
        expect(ok(s), isNull, reason: s);
      }
    });

    test('rejects http, other schemes, ports, queries and fragments', () {
      for (final s in [
        'http://image.tmdb.org/t/p/w500/x.jpg',
        'ftp://image.tmdb.org/t/p/w500/x.jpg',
        '//image.tmdb.org/t/p/w500/x.jpg',
        'https://image.tmdb.org:8443/t/p/w500/x.jpg',
        'https://image.tmdb.org/t/p/w500/x.jpg?api_key=1',
        'https://image.tmdb.org/t/p/w500/x.jpg#f',
      ]) {
        expect(ok(s), isNull, reason: s);
      }
    });

    test('rejects odd paths: traversal, encoding, wrong shape, non-image', () {
      for (final s in [
        'https://image.tmdb.org/t/p/w500/../x.jpg',
        'https://image.tmdb.org/t/p/w500/%2e%2e/x.jpg',
        'https://image.tmdb.org/t/p/w500/a%2Fb.jpg',
        'https://image.tmdb.org/t/p/w500//x.jpg',
        'https://image.tmdb.org/t/p/w500/x.svg',
        'https://image.tmdb.org/t/p/w500/x',
        'https://image.tmdb.org/t/p/huge/x.jpg',
        'https://image.tmdb.org/other/p/w500/x.jpg',
        'https://image.tmdb.org/t/p/w500/x.jpg/extra',
        'https://image.tmdb.org/',
        r'https://image.tmdb.org/t/p/w500/a\b.jpg',
        'https://artworks.thetvdb.com/x.jpg',
        'https://artworks.thetvdb.com/a/../x.jpg',
      ]) {
        expect(ok(s), isNull, reason: s);
      }
    });

    test('rejects null, empty and oversized input without throwing', () {
      expect(MetadataHosts.imageUri(null), isNull);
      expect(MetadataHosts.imageUri(''), isNull);
      expect(MetadataHosts.imageUri('https://[::'), isNull);
      expect(
        MetadataHosts.imageUri('https://image.tmdb.org/${'a' * 600}'),
        isNull,
      );
    });
  });

  group('MetadataHosts.allowsRequest', () {
    test('needs https, that exact host, default port, no credentials', () {
      const h = PublicHost.tmdbImages;
      expect(
        MetadataHosts.allowsRequest(h, Uri.parse('https://image.tmdb.org/a')),
        isTrue,
      );
      for (final s in [
        'http://image.tmdb.org/a',
        'https://api.themoviedb.org/a',
        'https://image.tmdb.org:444/a',
        'https://u@image.tmdb.org/a',
      ]) {
        expect(
          MetadataHosts.allowsRequest(h, Uri.parse(s)),
          isFalse,
          reason: s,
        );
      }
    });
  });

  group('MetadataHosts.sizedImageUri', () {
    Uri u(String s) => Uri.parse(s);

    test('swaps only `original` of the image host for the given size', () {
      expect(
        MetadataHosts.sizedImageUri(
          u('https://image.tmdb.org/t/p/original/a_B-1.png'),
          'w500',
        ),
        u('https://image.tmdb.org/t/p/w500/a_B-1.png'),
      );
    });

    test('leaves a sized image, another host and an odd size alone', () {
      for (final s in [
        'https://image.tmdb.org/t/p/w342/a.jpg',
        'https://image.tmdb.org/t/p/h632/a.jpg',
        'https://artworks.thetvdb.com/banners/original/a.jpg',
        'https://artworks.thetvdb.com/banners/posters/a.jpg',
      ]) {
        expect(MetadataHosts.sizedImageUri(u(s), 'w500'), u(s), reason: s);
      }
    });

    test('never builds an address imageUri would refuse', () {
      // A size outside the documented forms is not applied.
      for (final bad in ['', 'w', 'x500', '../a', 'w500/x', 'original']) {
        final r = MetadataHosts.sizedImageUri(
          u('https://image.tmdb.org/t/p/original/a.jpg'),
          bad,
        );
        expect(r, u('https://image.tmdb.org/t/p/original/a.jpg'), reason: bad);
      }
    });
  });
}
