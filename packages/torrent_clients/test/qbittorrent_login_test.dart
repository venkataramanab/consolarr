// SPDX-License-Identifier: GPL-3.0-or-later

// qBittorrent login answers per version, against a real local server and the
// real secure adapter. Up to 5.1 a login is `200` with `Ok.` or `Fails.`; from
// 5.2 it is `204` with no body on success, `401` on bad credentials, and `403`
// when the IP is banned. The session cookie is `SID` in 4.x and
// `QBT_SID_<port>` since 5.0.

import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:security/security.dart';
import 'package:test/test.dart';
import 'package:torrent_clients/torrent_clients.dart';

typedef _Handler = FutureOr<void> Function(HttpRequest request);

class _Local {
  _Local(this.server, this.requests);

  final HttpServer server;

  /// `METHOD path` plus `cookie` when a Cookie header came along.
  final List<String> requests;

  String get origin => 'http://127.0.0.1:${server.port}';

  static Future<_Local> start(_Handler handler) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final requests = <String>[];
    server.listen((request) async {
      final cookie = request.headers.value('cookie') == null ? '' : ' cookie';
      requests.add('${request.method} ${request.uri.path}$cookie');
      await handler(request);
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
    return _Local(server, requests);
  }
}

// Built at runtime: no session-shaped literal lives in the source.
String _sid() => List.filled(8, 'a').join();

QBittorrentClient _client(String origin) => QBittorrentClient(
  dio: DefaultSecureHttpClientFactory(pins: InMemoryPinStore()).create(
    ServerProfile.parse(
      id: 'p',
      name: 'n',
      kind: ServiceKind.qbittorrent,
      address: origin,
      allowCleartext: true,
    ).valueOrNull!,
  ),
  username: 'u',
  password: 'p',
);

/// Answers the login with [login]; every other route needs the session cookie.
Future<_Local> _server(_Handler login) => _Local.start((r) async {
  if (r.uri.path.endsWith('/auth/login')) return login(r);
  if (r.headers.value('cookie') == null) {
    r.response.statusCode = 403;
  } else {
    r.response.write('v5.2.0');
  }
});

void main() {
  group('qBittorrent login', () {
    test('4.x style: 200 Ok. with a SID cookie succeeds', () async {
      final s = await _server((r) {
        r.response
          ..headers.add('set-cookie', 'SID=${_sid()}; HttpOnly; path=/')
          ..write('Ok.');
      });
      final result = await _client(s.origin).fetchVersion();
      expect(result.valueOrNull, 'v5.2.0');
      expect(s.requests.last, endsWith('cookie'));
    });

    test('5.x style: 204, empty body and a port-suffixed cookie '
        'succeeds', () async {
      final s = await _server((r) {
        r.response
          ..statusCode = 204
          ..headers.add(
            'set-cookie',
            'QBT_SID_8080=${_sid()}; HttpOnly; SameSite=Lax; path=/',
          );
      });
      final result = await _client(s.origin).fetchVersion();
      expect(result.errorOrNull, isNull);
      expect(result.valueOrNull, 'v5.2.0');
      expect(s.requests.last, endsWith('cookie'));
    });

    test('200 Fails. is auth_failed', () async {
      final s = await _server((r) {
        r.response
          ..headers.add('set-cookie', 'SID=${_sid()}; path=/')
          ..write('Fails.');
      });
      final result = await _client(s.origin).fetchVersion();
      expect(result.errorOrNull?.category, ErrorCategory.authFailed);
      expect(result.errorOrNull?.debugDetail, isNot('banned'));
    });

    test('401 is auth_failed', () async {
      final s = await _server((r) => r.response.statusCode = 401);
      final result = await _client(s.origin).fetchVersion();
      expect(result.errorOrNull?.category, ErrorCategory.authFailed);
      expect(result.errorOrNull?.debugDetail, isNot('banned'));
    });

    test('403 is auth_failed with the banned detail', () async {
      final s = await _server((r) => r.response.statusCode = 403);
      final result = await _client(s.origin).fetchVersion();
      expect(result.errorOrNull?.category, ErrorCategory.authFailed);
      expect(result.errorOrNull?.debugDetail, 'banned');
    });

    test('204 without a session cookie is auth_failed', () async {
      final s = await _server((r) => r.response.statusCode = 204);
      final result = await _client(s.origin).fetchVersion();
      expect(result.errorOrNull?.category, ErrorCategory.authFailed);
      // Nothing but the login was sent.
      expect(s.requests, ['POST /api/v2/auth/login']);
    });

    test('200 Ok. without a session cookie is auth_failed', () async {
      final s = await _server((r) => r.response.write('Ok.'));
      final result = await _client(s.origin).fetchVersion();
      expect(result.errorOrNull?.category, ErrorCategory.authFailed);
    });

    test('5.1 with a renamed session cookie succeeds', () async {
      final s = await _server((r) {
        r.response
          ..headers.add('set-cookie', 'my_webui_session=${_sid()}; path=/')
          ..write('Ok.');
      });
      final result = await _client(s.origin).fetchVersion();
      expect(result.valueOrNull, 'v5.2.0');
      expect(s.requests.last, endsWith('cookie'));
    });

    group('a login that is not qBittorrent answering is auth_failed', () {
      test('Cloudflare Access HTML with its own cookie', () async {
        final s = await _server((r) {
          r.response
            ..headers.contentType = ContentType.html
            ..headers.add('set-cookie', 'CF_Authorization=${_sid()}; path=/')
            ..write('<html>Sign in with Cloudflare Access</html>');
        });
        final result = await _client(s.origin).fetchVersion();
        expect(result.errorOrNull?.category, ErrorCategory.authFailed);
        expect(s.requests, ['POST /api/v2/auth/login']);
      });

      test('200 with an empty body and a PHP session cookie', () async {
        final s = await _server((r) {
          r.response.headers.add('set-cookie', 'PHPSESSID=${_sid()}; path=/');
        });
        final result = await _client(s.origin).fetchVersion();
        expect(result.errorOrNull?.category, ErrorCategory.authFailed);
      });

      test('a same-origin 302 to a HTML login page with a cookie', () async {
        final s = await _Local.start((r) {
          if (r.uri.path.endsWith('/auth/login')) {
            r.response
              ..statusCode = 302
              ..headers.set('location', '/sign-in');
          } else {
            r.response
              ..headers.contentType = ContentType.html
              ..headers.add('set-cookie', 'PHPSESSID=${_sid()}; path=/')
              ..write('<html>Sign in</html>');
          }
        });
        final result = await _client(s.origin).fetchVersion();
        expect(result.errorOrNull?.category, ErrorCategory.authFailed);
        expect(s.requests.where((l) => l.endsWith('cookie')), isEmpty);
      });

      test('200 Ok. with only a proxy cookie', () async {
        for (final name in [
          'CF_Authorization',
          '__cf_bm',
          '__cflb',
          'cf_clearance',
        ]) {
          final s = await _server((r) {
            r.response
              ..headers.add('set-cookie', '$name=${_sid()}; path=/')
              ..write('Ok.');
          });
          final result = await _client(s.origin).fetchVersion();
          expect(
            result.errorOrNull?.category,
            ErrorCategory.authFailed,
            reason: name,
          );
        }
      });

      test('another 2xx body is not a login', () async {
        final s = await _server((r) {
          r.response
            ..statusCode = 202
            ..headers.add('set-cookie', 'SID=${_sid()}; path=/')
            ..write('Ok.');
        });
        final result = await _client(s.origin).fetchVersion();
        expect(result.errorOrNull?.category, ErrorCategory.authFailed);
      });

      test('200 with any other body is not a login', () async {
        final s = await _server((r) {
          r.response
            ..headers.add('set-cookie', 'SID=${_sid()}; path=/')
            ..write('Sure.');
        });
        final result = await _client(s.origin).fetchVersion();
        expect(result.errorOrNull?.category, ErrorCategory.authFailed);
      });
    });

    test('a proxy cookie next to the session cookie is not replayed', () async {
      String? sent;
      final s = await _Local.start((r) {
        if (r.uri.path.endsWith('/auth/login')) {
          r.response
            ..headers.add('set-cookie', 'CF_Authorization=${_sid()}; path=/')
            ..headers.add('set-cookie', 'SID=${_sid()}; path=/')
            ..write('Ok.');
        } else {
          sent = r.headers.value('cookie');
          r.response.write('v5.2.0');
        }
      });
      final result = await _client(s.origin).fetchVersion();
      expect(result.valueOrNull, 'v5.2.0');
      expect(sent, startsWith('SID='));
      expect(sent, isNot(contains('CF_Authorization')));
    });

    test('a login answered by another origin is refused with its own '
        'reason', () async {
      final other = await _Local.start((r) {
        r.response
          ..statusCode = 204
          ..headers.add('set-cookie', 'QBT_SID_1=${_sid()}; path=/');
      });
      final home = await _Local.start((r) {
        r.response
          ..statusCode = 302
          ..headers.set('location', '${other.origin}/api/v2/auth/login');
      });
      final error = (await _client(home.origin).fetchVersion()).errorOrNull;
      expect(error, isA<RedirectRefusedError>());
      expect(
        (error! as RedirectRefusedError).reason,
        RedirectRefusalReason.answeredElsewhere,
      );
    });

    test('a login answered by another origin is refused', () async {
      final other = await _Local.start((r) {
        r.response
          ..statusCode = 204
          ..headers.add('set-cookie', 'QBT_SID_1=${_sid()}; path=/');
      });
      final home = await _Local.start((r) {
        r.response
          ..statusCode = 302
          ..headers.set('location', '${other.origin}/api/v2/auth/login');
      });
      final result = await _client(home.origin).fetchVersion();
      expect(result.errorOrNull?.category, ErrorCategory.redirectRefused);
      expect(other.requests.where((l) => l.endsWith('cookie')), isEmpty);
    });
  });
}
