// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

/// One request as a local TLS server saw it, in full.
class SeenRequest {
  SeenRequest({
    required this.method,
    required this.requestLine,
    required this.path,
    required this.query,
    required this.host,
    required this.headers,
  });

  final String method;

  /// The request target exactly as sent: path and query.
  final String requestLine;
  final String path;
  final String query;

  /// The `Host` header: the real public host name, since the client connects
  /// to the local server but keeps the host name in the URL.
  final String host;

  /// Lower-case header name to value.
  final Map<String, String> headers;

  /// Everything the request carried as one string, for "never appears" scans.
  String get everything =>
      '$method $requestLine\n$host\n${[for (final e in headers.entries) '${e.key}: ${e.value}'].join('\n')}';
}

/// A local TLS server standing in for the public hosts. Its certificate is
/// issued by a throw-away CA (written to a temporary directory at test time
/// with the `openssl` CLI; nothing is committed) and is valid for [hosts]. It
/// records every request and answers through [handler].
class RecordingTlsServer {
  RecordingTlsServer._(this._server, this._dir, this.caPem, this.handler);

  final HttpServer _server;
  final Directory _dir;

  /// The PEM bytes of the CA, for `publicTestRootsPem`.
  final List<int> caPem;

  /// Answers a request; the default is `200 {}`.
  FutureOr<void> Function(HttpRequest request) handler;

  final List<SeenRequest> seen = [];

  int get port => _server.port;

  static Future<RecordingTlsServer> start({
    required List<String> hosts,
    required FutureOr<void> Function(HttpRequest) handler,
  }) async {
    final dir = Directory.systemTemp.createTempSync('consolarr_tls');
    String p(String n) => '${dir.path}/$n';
    void run(List<String> args) {
      final r = Process.runSync('openssl', args);
      if (r.exitCode != 0) {
        throw StateError('openssl ${args.first} failed: ${r.stderr}');
      }
    }

    run([
      'req', '-x509', '-newkey', 'rsa:2048', '-nodes', //
      '-keyout', p('ca.key'), '-out', p('ca.pem'), '-days', '2',
      '-subj', '/CN=Test Root CA',
      '-addext', 'basicConstraints=critical,CA:TRUE',
      '-addext', 'keyUsage=critical,keyCertSign,cRLSign',
    ]);
    File(p('leaf.ext')).writeAsStringSync(
      'subjectAltName=${[for (final h in hosts) 'DNS:$h'].join(',')}\n',
    );
    run([
      'req', '-newkey', 'rsa:2048', '-nodes', '-keyout', p('leaf.key'), //
      '-out', p('leaf.csr'), '-subj', '/CN=${hosts.first}',
    ]);
    run([
      'x509', '-req', '-in', p('leaf.csr'), '-CA', p('ca.pem'), //
      '-CAkey', p('ca.key'), '-CAcreateserial', '-out', p('leaf.pem'),
      '-days', '2', '-extfile', p('leaf.ext'),
    ]);
    final context = SecurityContext()
      ..useCertificateChain(p('leaf.pem'))
      ..usePrivateKey(p('leaf.key'));
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    final s = RecordingTlsServer._(
      server,
      dir,
      File(p('ca.pem')).readAsBytesSync(),
      handler,
    );
    server.listen(s._onRequest);
    return s;
  }

  Future<void> _onRequest(HttpRequest r) async {
    final headers = <String, String>{};
    r.headers.forEach((name, values) => headers[name] = values.join(','));
    seen.add(
      SeenRequest(
        method: r.method,
        requestLine: r.uri.toString(),
        path: r.uri.path,
        query: r.uri.query,
        host: r.headers.host ?? '',
        headers: headers,
      ),
    );
    try {
      await handler(r);
    } finally {
      await r.response.close();
    }
  }

  Future<void> close() async {
    await _server.close(force: true);
    if (_dir.existsSync()) _dir.deleteSync(recursive: true);
  }
}
