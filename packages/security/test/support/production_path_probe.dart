// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:security/security.dart';

/// Test harness: requests of the production public client, with no test
/// connect, in a process of their own.
///
/// A local TLS server stands in for a public host without touching the
/// client: the only route to it is a local `CONNECT` tunnel that
/// `HttpClient` finds through the standard `https_proxy` environment variable
/// (the tunnel sends its Nth connection to the Nth case's server). The
/// `SecurityContext`, the handshake and the host-name check are the
/// production ones.
///
/// Each argument is one case, run in order with one connection each:
/// `<trusted roots PEM file | ->,<server (additionalTrustedRootsPem) roots PEM
/// file | ->`. For each case it prints one line: the error category code of
/// the failure, or `ok <status>`.
Future<void> main(List<String> args) async {
  List<int>? read(String path) =>
      path == '-' ? null : File(path).readAsBytesSync();
  for (final arg in args) {
    final parts = arg.split(',');
    final dio = DefaultSecureHttpClientFactory(
      pins: InMemoryPinStore(),
      publicTestRootsPem: read(parts[0]),
      additionalTrustedRootsPem: read(parts[1]),
    ).createPublic(PublicHost.tmdbImages);
    try {
      final r = await dio.getUri<Object>(
        Uri.parse('https://${MetadataHosts.tmdbImages}/t/p/w500/a.jpg'),
      );
      stdout.writeln('ok ${r.statusCode}');
    } on DioException catch (e) {
      stdout.writeln(appErrorFromDio(e).category.code);
    } finally {
      dio.close(force: true);
    }
  }
}
