// SPDX-License-Identifier: GPL-3.0-or-later

// Default off is a hard guarantee: with Enhanced metadata off the app opens no
// connection to any public host, even when the server's models carry a
// `remoteUrl` for every image. The tripwire is the harness network recorder;
// the control case proves it would fire.

import 'dart:async';
import 'dart:io';

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/radarr/application/radarr_providers.dart'
    as radarr;
import 'package:consolarr/features/sonarr/application/sonarr_providers.dart'
    as sonarr;
import 'package:consolarr/src/images/public_artwork.dart';
import 'package:consolarr/src/images/public_artwork_providers.dart';
import 'package:consolarr/src/providers.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:security/security.dart';
import 'package:test_harness/test_harness.dart';

final _hash = 'cd' * 32;

/// A server model whose every image is a proxy route with a public remote URL.
Map<String, Object?> _movieJson() => {
  'id': 0,
  'title': 'Lookup Result Title',
  'sortTitle': 'lookup result title',
  'year': 2024,
  'status': 'released',
  'monitored': false,
  'images': [
    for (final t in ['poster', 'banner', 'fanart', 'cover'])
      {
        'coverType': t,
        'url': '/MediaCoverProxy/$_hash/$t.jpg',
        'remoteUrl': 'https://image.tmdb.org/t/p/original/$t.jpg',
      },
  ],
};

Map<String, Object?> _seriesJson() => {
  'id': 0,
  'title': 'Lookup Result Series',
  'sortTitle': 'lookup result series',
  'year': 2024,
  'status': 'continuing',
  'monitored': false,
  'images': [
    {
      'coverType': 'poster',
      'url': '/MediaCoverProxy/$_hash/poster.jpg',
      'remoteUrl': 'https://artworks.thetvdb.com/banners/posters/1-1.jpg',
    },
  ],
};

/// Counts how many public clients were asked for, and what each one did.
class _CountingFactory implements SecureHttpClientFactory {
  _CountingFactory(this._inner);

  final DefaultSecureHttpClientFactory _inner;
  final publicClients = <PublicHost>[];

  @override
  Dio create(ServerProfile profile) => _inner.create(profile);

  @override
  Dio createPublic(PublicHost host) {
    publicClients.add(host);
    return _inner.createPublic(host);
  }
}

/// A loopback port nothing listens on: every public connection is refused
/// locally, so no real host is ever reached.
Future<int> _closedPort() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = s.port;
  await s.close();
  return port;
}

DefaultSecureHttpClientFactory _unreachable(int port) =>
    DefaultSecureHttpClientFactory(
      pins: InMemoryPinStore(),
      publicConnect: (_) => Socket.connect(InternetAddress.loopbackIPv4, port),
    );

Future<void> _load(ImageProvider provider) {
  final done = Completer<void>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      if (!done.isCompleted) done.complete();
      stream.removeListener(listener);
    },
    onError: (Object e, StackTrace? st) {
      if (!done.isCompleted) done.complete(); // failure is the expected end
      stream.removeListener(listener);
    },
  );
  stream.addListener(listener);
  return done.future;
}

void main() {
  late List<RequestOptions> serverRequests;
  late Dio serverDio;

  setUp(() {
    serverRequests = [];
    serverDio = Dio(BaseOptions(baseUrl: 'https://radarr.example'))
      ..httpClientAdapter = StubAdapter((o) {
        serverRequests.add(o);
        return ResponseBody.fromString('', 404);
      });
  });

  test('the setting is off by default and the source does not exist', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(enhancedMetadataEnabledProvider), isFalse);
    expect(container.read(publicArtworkSourceProvider), isNull);
  });

  testWidgets('off: loading every lookup image opens zero public connections', (
    tester,
  ) async {
    final factory = _CountingFactory(
      _unreachable((await tester.runAsync(_closedPort))!),
    );
    final container = ProviderContainer(
      overrides: [secureHttpClientFactoryProvider.overrideWithValue(factory)],
    );
    addTearDown(container.dispose);
    final recorder = AccessRecorder();

    await tester.runAsync(
      () => recordNetworkWhile(recorder, () async {
        final radarrSource = radarr.ArtworkSource(
          dio: serverDio,
          api: RadarrClient(dio: serverDio),
          publicSource: container.read(publicArtworkSourceProvider),
        );
        final movie = RadarrMovie.fromJson(_movieJson());
        for (final type in [
          ArrImageType.poster,
          ArrImageType.banner,
          ArrImageType.fanart,
          ArrImageType.cover,
        ]) {
          final image = radarrSource.image(movie, type);
          expect(image, isNotNull);
          expect(image.runtimeType.toString(), 'SecureNetworkImage');
          await _load(image!);
        }

        final sonarrSource = sonarr.ArtworkSource(
          dio: serverDio,
          api: SonarrClient(dio: serverDio),
          publicSource: container.read(publicArtworkSourceProvider),
        );
        final series = SonarrSeries.fromJson(_seriesJson());
        final poster = sonarrSource.poster(series);
        expect(poster.runtimeType.toString(), 'SecureNetworkImage');
        await _load(poster!);
      }),
    );

    expect(factory.publicClients, isEmpty);
    expect(recorder.events, isEmpty);
    // The server's UI-only proxy route is not requested either.
    expect(serverRequests, isEmpty);
  });

  testWidgets('control: on, the same models do reach the public client', (
    tester,
  ) async {
    final factory = _CountingFactory(
      _unreachable((await tester.runAsync(_closedPort))!),
    );
    final container = ProviderContainer(
      overrides: [
        secureHttpClientFactoryProvider.overrideWithValue(factory),
        enhancedMetadataEnabledProvider.overrideWithValue(true),
      ],
    );
    addTearDown(container.dispose);
    final recorder = AccessRecorder();

    await tester.runAsync(
      () => recordNetworkWhile(recorder, () async {
        final source = radarr.ArtworkSource(
          dio: serverDio,
          api: RadarrClient(dio: serverDio),
          publicSource: container.read(publicArtworkSourceProvider),
        );
        final image = source.image(
          RadarrMovie.fromJson(_movieJson()),
          ArrImageType.poster,
        );
        expect(image, isA<PublicNetworkImage>());
        await _load(image!);
      }),
    );

    expect(factory.publicClients, [PublicHost.tmdbImages]);
    expect(recorder.events, contains('network: HttpClient created'));
    // Still nothing for the server's own proxy route.
    expect(serverRequests, isEmpty);
  });

  testWidgets('on: images the server serves itself never use a public host', (
    tester,
  ) async {
    final factory = _CountingFactory(_unreachable(1));
    final container = ProviderContainer(
      overrides: [
        secureHttpClientFactoryProvider.overrideWithValue(factory),
        enhancedMetadataEnabledProvider.overrideWithValue(true),
      ],
    );
    addTearDown(container.dispose);
    final source = radarr.ArtworkSource(
      dio: serverDio,
      api: RadarrClient(dio: serverDio),
      publicSource: container.read(publicArtworkSourceProvider),
    );
    final owned = RadarrMovie.fromJson({
      ..._movieJson(),
      'id': 7,
      'images': [
        {
          'coverType': 'poster',
          'url': '/MediaCover/7/poster.jpg',
          'remoteUrl': 'https://image.tmdb.org/t/p/original/p.jpg',
        },
      ],
    });
    final image = source.image(owned, ArrImageType.poster)!;
    expect(image.runtimeType.toString(), 'SecureNetworkImage');
    expect(factory.publicClients, isEmpty);
  });
}
