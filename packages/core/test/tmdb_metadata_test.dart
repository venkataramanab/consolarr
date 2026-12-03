// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:core/core.dart';
import 'package:test/test.dart';

/// Built at run time: a literal would look like a real token to scanners.
String _canary([int length = 40]) => List.generate(
  length,
  (i) => 'abcdefghijklmnopqrstuvwxyz0123456789'[(i * 7 + 3) % 36],
).join();

void main() {
  group('TmdbToken.normalize', () {
    test('keeps a plausible token and trims surrounding blanks', () {
      final t = _canary();
      expect(TmdbToken.normalize('  $t\n'), t);
      expect(TmdbToken.normalize('${_canary(20)}.${_canary(30)}-_'), isNotNull);
    });

    test('refuses empty, short, long and unsafe text', () {
      expect(TmdbToken.normalize(null), isNull);
      expect(TmdbToken.normalize(''), isNull);
      expect(TmdbToken.normalize('   '), isNull);
      expect(TmdbToken.normalize('short'), isNull);
      expect(TmdbToken.normalize(_canary(4097)), isNull);
      // A header-injection attempt, a space inside, a quote, a non-ASCII char.
      expect(TmdbToken.normalize('${_canary()}\r\nX-Evil: 1'), isNull);
      expect(TmdbToken.normalize('${_canary()} ${_canary()}'), isNull);
      expect(TmdbToken.normalize('${_canary()}"'), isNull);
      expect(TmdbToken.normalize('${_canary()}é'), isNull);
    });
  });

  group('MetadataHosts.profileImageUri', () {
    test('builds the sized headshot address from a profile path', () {
      expect(
        MetadataHosts.profileImageUri('/lRsRgnksAhBRXwAB68MFjmTtLrk.jpg'),
        Uri.parse(
          'https://image.tmdb.org/t/p/w185/lRsRgnksAhBRXwAB68MFjmTtLrk.jpg',
        ),
      );
    });

    test('refuses anything that is not one image file name', () {
      for (final bad in <String?>[
        null,
        '',
        '/',
        'noslash.jpg',
        '/a/b.jpg',
        '/../x.jpg',
        '/x.svg',
        '/x.jpg?y=1',
        '/x.jpg#f',
        '//evil.example/x.jpg',
        r'/x\y.jpg',
        '/%2e%2e.jpg',
        'https://evil.example/x.jpg',
      ]) {
        expect(MetadataHosts.profileImageUri(bad), isNull, reason: '$bad');
      }
    });
  });

  group('TmdbId', () {
    test('a positive number only', () {
      expect(TmdbId.valid(1399), isTrue);
      expect(TmdbId.valid(0), isFalse);
      expect(TmdbId.valid(-4), isFalse);
      expect(TmdbId.valid(null), isFalse);
    });
  });

  test('the token help page is a tap-only external host', () {
    expect(ExternalHosts.all, contains(ExternalHosts.tmdbDeveloper));
    expect(
      ExternalHosts.allows(ExternalHosts.tmdbTokenHelp),
      isTrue,
      reason: 'the help link must pass the launcher check',
    );
    expect(ExternalHosts.tmdbTokenHelp.scheme, 'https');
  });
}
