// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:consolarr/features/settings/data/settings_store.dart';
import 'package:consolarr/features/settings/application/settings_providers.dart';
import 'package:consolarr/features/settings/domain/app_settings.dart';
import 'package:consolarr/src/first_frame.dart';
import 'package:consolarr/src/images/public_artwork_providers.dart';
import 'package:consolarr/src/metadata/tmdb_client.dart';
import 'package:consolarr/src/metadata/tmdb_providers.dart';
import 'package:consolarr/src/providers.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:security/security.dart';
import 'package:test_harness/test_harness.dart';

import 'screens_support.dart';

/// A token-shaped value built at run time (never a literal: scanners).
String tokenCanary([String tag = 'a']) {
  final body = List.generate(
    44,
    (i) =>
        'abcdefghijklmnopqrstuvwxyz0123456789'[(i * 11 + tag.codeUnitAt(0)) %
            36],
  ).join();
  return '$tag.$body.${DateTime.now().microsecondsSinceEpoch}';
}

ResponseBody tmdbJson(Object body, [int status = 200]) =>
    ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

Future<T> inlineRunner<T>(T Function() f) async => f();

/// An in-memory secret store that records which keys were read.
class RecordingSecretStore extends InMemorySecretStore {
  RecordingSecretStore([super.initial]);

  final List<String> reads = [];

  @override
  Future<String?> read(String key) {
    reads.add(key);
    return super.read(key);
  }
}

/// Everything an Enhanced metadata test needs: settings, an in-memory secret
/// store, and a TMDB client over a scripted adapter that records requests.
class MetadataHarness {
  MetadataHarness({
    bool enabled = false,
    String? token,
    this.answer,
    Map<String, String>? extraStored,
    InMemorySettingsStore? store,
  }) : secrets = RecordingSecretStore({
         if (token != null) TmdbToken.secretKey: token,
       }),
       screens = ScreenHarness(
         stored: {
           if (enabled) SettingsKeys.enhancedMetadata: '1',
           ...?extraStored,
         },
         store: store,
       );

  final RecordingSecretStore secrets;
  final ScreenHarness screens;

  /// Answers a TMDB request; the default accepts everything.
  FutureOr<ResponseBody> Function(RequestOptions)? answer;

  /// Every request the TMDB client made.
  final List<RequestOptions> requests = [];

  late final Dio _dio = Dio(
    BaseOptions(baseUrl: 'https://${MetadataHosts.tmdbApi}'),
  )..httpClientAdapter = _Adapter(this);

  /// Only what Enhanced metadata itself needs (settings, secret store, TMDB
  /// client): for screens of another feature that bring their own clock and
  /// session overrides.
  List<Override> get coreOverrides => [...storageOverrides, clientOverride];

  /// The stored settings and the secret store only (the real TMDB client
  /// provider stays).
  List<Override> get storageOverrides => [
    firstFrameDoneProvider.overrideWith(_DoneFirstFrame.new),
    settingsStoreProvider.overrideWithValue(screens.base.store),
    secretStoreProvider.overrideWithValue(secrets),
  ];

  /// A TMDB client over the scripted adapter, while the setting is on.
  Override get clientOverride => tmdbClientProvider.overrideWith(
    (ref) => ref.watch(enhancedMetadataEnabledProvider)
        ? TmdbClient(
            dio: _dio,
            readToken: () => secrets.read(TmdbToken.secretKey),
            runner: inlineRunner,
          )
        : null,
  );

  List<Override> get overrides => [
    ...screens.overrides,
    secretStoreProvider.overrideWithValue(secrets),
    clientOverride,
  ];

  Widget app(HarnessVariant v, Widget home) => ProviderScope(
    overrides: overrides,
    child: harnessApp(
      v,
      ConsolarrEffectsScope(reduceMotion: true, child: home),
    ),
  );
}

class _DoneFirstFrame extends FirstFrameDone {
  @override
  bool build() => true;
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.h);

  final MetadataHarness h;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    h.requests.add(options);
    final answer = h.answer;
    return answer == null ? tmdbJson({'success': true}) : await answer(options);
  }

  @override
  void close({bool force = false}) {}
}
