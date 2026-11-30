// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:security/security.dart';
import 'package:test/test.dart';

import 'support/certs.dart';
import 'support/test_server.dart';

/// The reason a refused request carries, found through the Dio error.
Future<RedirectRefusedError> _refused(Future<Object?> call) async {
  try {
    await call;
  } on DioException catch (e) {
    final error = appErrorFromDio(e);
    expect(error.category, ErrorCategory.redirectRefused);
    expect(error, isA<RedirectRefusedError>());
    return error as RedirectRefusedError;
  }
  fail('expected a failure');
}

void main() {
  late CertFactory certs;
  final servers = <TestServer>[];

  setUpAll(() => certs = CertFactory.create());
  tearDownAll(() => certs.dispose());
  tearDown(() async {
    for (final s in servers) {
      await s.close();
    }
    servers.clear();
  });

  Future<TestServer> serve({TestCert? cert, Handler? handler}) async {
    final s = await TestServer.start(cert: cert, handler: handler);
    servers.add(s);
    return s;
  }

  Dio plainDio(TestServer s) =>
      DefaultSecureHttpClientFactory(pins: InMemoryPinStore())
          .create(s.profile(allowCleartext: true));

  void redirect(HttpRequest r, int status, String location) {
    r.response
      ..statusCode = status
      ..headers.set('location', location);
  }

  group('redirect refusal reasons', () {
    test('downgrade: https redirecting to http', () async {
      final plain = await serve();
      final cert = certs.selfSigned();
      final s = await serve(
        cert: cert,
        handler: (r) => redirect(r, 302, '${plain.origin}/x'),
      );
      final pins = InMemoryPinStore();
      final profile = s.profile();
      final key = PinKey.forProfile(profile);
      final fp = CertificateFingerprint.parse(cert.sha256Hex);
      await pins.write(
        key,
        fp,
        UserPinConfirmation.userAccepted(key: key, fingerprint: fp),
      );
      final dio = DefaultSecureHttpClientFactory(pins: pins).create(profile);
      final err = await _refused(dio.get<Object>('/start'));
      expect(err.reason, RedirectRefusalReason.downgrade);
      expect(err.reason.code, 'downgrade');
      expect(err.status, 302);
      // Same loopback host, different port: still the same host.
      expect(err.target, RedirectTargetRelation.sameHost);
      expect(plain.seen, isEmpty);
    });

    test('scheme: a target that is not http or https', () async {
      final s = await serve(
        handler: (r) => redirect(r, 301, 'ftp://files.invalid/x'),
      );
      final err = await _refused(plainDio(s).get<Object>('/a'));
      expect(err.reason, RedirectRefusalReason.scheme);
      expect(err.status, 301);
      expect(err.target, RedirectTargetRelation.otherHost);
    });

    test('cross_host_cleartext: http to another host', () async {
      final s = await serve(
        handler: (r) => redirect(r, 302, 'http://other.invalid/x'),
      );
      final err = await _refused(plainDio(s).get<Object>('/a'));
      expect(err.reason, RedirectRefusalReason.crossHostCleartext);
      expect(err.reason.code, 'cross_host_cleartext');
      expect(err.status, 302);
      expect(err.target, RedirectTargetRelation.otherHost);
    });

    test('method: a POST met by a 307', () async {
      final s = await serve(handler: (r) => redirect(r, 307, '/done'));
      final err = await _refused(plainDio(s).post<Object>('/a', data: 'a=b'));
      expect(err.reason, RedirectRefusalReason.method);
      expect(err.status, 307);
      expect(err.target, RedirectTargetRelation.sameHost);
      expect(s.seen, hasLength(1));
    });

    test('too_many_hops: a redirect loop', () async {
      final s = await serve(handler: (r) => redirect(r, 302, '/loop'));
      final err = await _refused(plainDio(s).get<Object>('/loop'));
      expect(err.reason, RedirectRefusalReason.tooManyHops);
      expect(err.status, 302);
      expect(err.target, RedirectTargetRelation.sameHost);
      expect(s.seen, hasLength(6));
    });

    test('bad_location: a Location that does not parse', () async {
      final s = await serve(handler: (r) => redirect(r, 302, 'http://[::1'));
      final err = await _refused(plainDio(s).get<Object>('/a'));
      expect(err.reason, RedirectRefusalReason.badLocation);
      expect(err.status, 302);
      expect(err.target, isNull);
    });

    test('first_hop_origin: a request to another origin', () async {
      final s = await serve();
      final other = await serve();
      final err = await _refused(
        plainDio(s).get<Object>('${other.origin}/api'),
      );
      expect(err.reason, RedirectRefusalReason.firstHopOrigin);
      expect(err.reason.code, 'first_hop_origin');
      expect(err.status, isNull);
      expect(err.target, isNull);
      expect(other.seen, isEmpty);
    });

    test('reason and target codes are closed lowercase snake_case', () {
      final word = RegExp(r'^[a-z]+(_[a-z]+)*$');
      for (final r in RedirectRefusalReason.values) {
        expect(r.code, matches(word));
      }
      for (final t in RedirectTargetRelation.values) {
        expect(t.code, matches(word));
      }
      expect(RedirectRefusalReason.values.map((r) => r.code), [
        'downgrade',
        'scheme',
        'cross_host_cleartext',
        'method',
        'too_many_hops',
        'bad_location',
        'first_hop_origin',
        'answered_elsewhere',
        'off_host',
      ]);
    });
  });

  group('RedirectRefusedError equality', () {
    const plain = AppError(ErrorCategory.redirectRefused);
    const typed = RedirectRefusedError(RedirectRefusalReason.downgrade);

    test('is symmetric against a plain AppError of the same category', () {
      expect(plain == typed, typed == plain);
      expect(plain == typed, isFalse);
    });

    test('compares reason, target, status and detail', () {
      expect(
        const RedirectRefusedError(
          RedirectRefusalReason.method,
          target: RedirectTargetRelation.sameHost,
          status: 307,
        ),
        const RedirectRefusedError(
          RedirectRefusalReason.method,
          target: RedirectTargetRelation.sameHost,
          status: 307,
        ),
      );
      expect(
        const RedirectRefusedError(RedirectRefusalReason.method) ==
            const RedirectRefusedError(RedirectRefusalReason.scheme),
        isFalse,
      );
    });
  });

  test('answered_elsewhere is a closed, log-safe reason', () {
    expect(RedirectRefusalReason.answeredElsewhere.code, 'answered_elsewhere');
    for (final reason in RedirectRefusalReason.values) {
      expect(reason.code, matches(RegExp(r'^[a-z]+(_[a-z]+)*$')));
    }
  });
}
