// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:security/security.dart';

/// Test harness: one request of the production public client, with no test
/// connect, in its own process.
///
/// A process of its own is how a local TLS server stands in for a public host
/// without touching the client: the only route to it is the standard
/// `https_proxy` environment variable (a local `CONNECT` tunnel), which
/// `HttpClient` honours by itself. The `SecurityContext`, the handshake and
/// the host-name check are the production ones.
///
/// Arguments: `<trusted roots PEM file | ->` and
/// `<server (additionalTrustedRootsPem) roots PEM file | ->`. Prints the
/// error category code of the failure, or `ok <status>`.
Future<void> main(List<String> args) async {
  List<int>? read(String path) =>
      path == '-' ? null : File(path).readAsBytesSync();
  final dio = DefaultSecureHttpClientFactory(
    pins: InMemoryPinStore(),
    publicTestRootsPem: read(args[0]),
    additionalTrustedRootsPem: read(args[1]),
  ).createPublic(PublicHost.tmdbImages);
  try {
    final r = await dio.getUri<Object>(
      Uri.parse('https://${MetadataHosts.tmdbImages}/t/p/w500/a.jpg'),
    );
    stdout.write('ok ${r.statusCode}');
  } on DioException catch (e) {
    stdout.write(appErrorFromDio(e).category.code);
  } finally {
    dio.close(force: true);
  }
}
