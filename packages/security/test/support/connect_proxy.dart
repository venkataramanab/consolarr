// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A local HTTP `CONNECT` proxy that tunnels every request to one local port.
///
/// A test-only way to put a local TLS server behind a real host name without
/// touching the production client: the `HttpClient` under test still builds
/// its own `SecurityContext` and does its own handshake (host-name check
/// included) over the tunnel. Pair it with [runWithProxy].
class ConnectProxy {
  ConnectProxy._(this._server, this.targetPort);

  final ServerSocket _server;
  final int targetPort;

  /// Every `CONNECT` target (`host:port`) the client asked for.
  final List<String> requested = [];
  final List<Socket> _open = [];

  static Future<ConnectProxy> start(int targetPort) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final proxy = ConnectProxy._(server, targetPort);
    server.listen(proxy._onClient);
    return proxy;
  }

  int get port => _server.port;

  void _onClient(Socket client) {
    _open.add(client);
    final head = <int>[];
    late StreamSubscription<List<int>> sub;
    Socket? upstream;
    sub = client.listen(
      (chunk) async {
        if (upstream != null) {
          upstream!.add(chunk);
          return;
        }
        head.addAll(chunk);
        final text = latin1.decode(head);
        if (!text.contains('\r\n\r\n')) return;
        sub.pause();
        requested.add(text.split(' ')[1]);
        final up = await Socket.connect(
          InternetAddress.loopbackIPv4,
          targetPort,
        );
        upstream = up;
        _open.add(up);
        client.add(
          latin1.encode('HTTP/1.1 200 Connection established\r\n\r\n'),
        );
        await client.flush();
        unawaited(client.addStream(up).catchError((_) => null));
        sub.resume();
      },
      onError: (_) {},
      onDone: () => upstream?.destroy(),
    );
  }

  Future<void> close() async {
    for (final s in _open) {
      s.destroy();
    }
    await _server.close();
  }
}

/// Runs [body] with every `HttpClient` created inside it routed through
/// [proxy] (the process-wide proxy lookup only; no certificate handling).
Future<T> runWithProxy<T>(ConnectProxy proxy, Future<T> Function() body) =>
    HttpOverrides.runZoned(
      body,
      findProxyFromEnvironment: (_, _) => 'PROXY 127.0.0.1:${proxy.port}',
    );
