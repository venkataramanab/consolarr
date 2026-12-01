// SPDX-License-Identifier: GPL-3.0-or-later

// Default off, extended to the screens Enhanced metadata added: with the
// setting off (the default) the settings screens, the series detail and the
// movie detail open no connection to any public host, even with a token
// saved and every server model carrying a `remoteUrl`. The control case
// proves the tripwire fires when the setting is on.

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/radarr/presentation/movie_detail_screen.dart';
import 'package:consolarr/features/settings/presentation/metadata_screen.dart';
import 'package:consolarr/features/settings/presentation/settings_screen.dart';
import 'package:consolarr/features/sonarr/application/detail_providers.dart';
import 'package:consolarr/features/sonarr/presentation/detail/series_detail_screen.dart';
import 'package:consolarr/src/providers.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:security/security.dart';
import 'package:test_harness/test_harness.dart';

import '../radarr/harness.dart' as radarr_harness;
import '../radarr/support.dart';
import '../settings/metadata_support.dart';
import '../sonarr/fakes.dart';
import '../sonarr/detail_harness.dart';

/// Counts the public clients asked for; refuses to build one that connects.
class _Counting implements SecureHttpClientFactory {
  final publicClients = <PublicHost>[];

  @override
  Dio create(ServerProfile profile) => throw UnimplementedError();

  @override
  Dio createPublic(PublicHost host) {
    publicClients.add(host);
    return Dio(
      BaseOptions(baseUrl: 'https://${host.host}'),
    )..httpClientAdapter = StubAdapter((o) => ResponseBody.fromString('', 404));
  }
}

const _v = HarnessVariant(
  size: Size(360, 1400),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

RadarrMovie _movie() => RadarrMovie(
  id: 7,
  title: 'Example Movie',
  sortTitle: 'example movie',
  year: 2024,
  monitored: true,
  hasFile: false,
  qualityProfileId: 1,
  minimumAvailability: MinimumAvailability.released,
  images: const [
    ArrImage(
      type: ArrImageType.poster,
      url: '/MediaCoverProxy/ab/poster.jpg',
      remoteUrl: 'https://image.tmdb.org/t/p/original/p.jpg',
    ),
  ],
);

void main() {
  for (final enabled in [false, true]) {
    final label = enabled ? 'control, on' : 'off';

    testWidgets('$label: settings screens and series detail', (tester) async {
      final factory = _Counting();
      final meta = MetadataHarness(enabled: enabled, token: tokenCanary());
      final recorder = AccessRecorder();
      applyVariantView(tester, _v);
      await recordNetworkWhile(recorder, () async {
        // The Enhanced metadata screen and the settings hub.
        for (final home in <Widget>[
          const MetadataScreen(),
          const Scaffold(body: SettingsScreen()),
        ]) {
          await tester.pumpWidget(
            ProviderScope(
              key: UniqueKey(),
              overrides: [
                ...meta.screens.overrides,
                secretStoreProvider.overrideWithValue(meta.secrets),
                secureHttpClientFactoryProvider.overrideWithValue(factory),
              ],
              child: harnessApp(_v, home),
            ),
          );
          await tester.pumpAndSettle();
        }
        // The series detail (a TVDB id, no TMDB id, a token saved).
        final api = detailApi();
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              ...meta.storageOverrides,
              ...sonarrTestOverrides(api),
              detailArtworkProvider.overrideWithValue(null),
              secureHttpClientFactoryProvider.overrideWithValue(factory),
            ],
            child: harnessApp(_v, const SeriesDetailScreen(seriesId: 1)),
          ),
        );
        await tester.pumpAndSettle();
      });
      if (enabled) {
        // The series lookup asked for the API client (and nothing else yet).
        expect(factory.publicClients, contains(PublicHost.tmdbApi));
        expect(recorder.events, isEmpty, reason: 'clients here are stubs');
      } else {
        expect(factory.publicClients, isEmpty);
        expect(recorder.events, isEmpty);
      }
    });

    testWidgets('$label: movie detail with a proxy-only poster and a cast', (
      tester,
    ) async {
      final factory = _Counting();
      final api = FakeRadarrApi(moviesResult: Result.ok([_movie()]))
        ..movieResult = Result.ok(_movie())
        ..creditsResult = Result.ok([
          const RadarrCredit(
            name: 'Ana Example',
            images: [
              ArrImage(
                type: ArrImageType.headshot,
                url: '/MediaCoverProxy/ab/a.jpg',
                remoteUrl: 'https://image.tmdb.org/t/p/original/a.jpg',
              ),
            ],
          ),
        ])
        ..creditPhotos['Ana Example'] = Uri.parse(
          'https://radarr.example/MediaCoverProxy/ab/a.jpg',
        );
      final meta = MetadataHarness(enabled: enabled);
      final recorder = AccessRecorder();
      applyVariantView(tester, _v);
      await recordNetworkWhile(recorder, () async {
        await tester.pumpWidget(
          radarr_harness.radarrApp(
            _v,
            api,
            const MovieDetailScreen(movieId: 7),
            extra: [
              ...meta.storageOverrides,
              secureHttpClientFactoryProvider.overrideWithValue(factory),
            ],
          ),
        );
        await tester.pumpAndSettle();
      });
      expect(find.text('Ana Example'), findsOneWidget);
      if (enabled) {
        expect(factory.publicClients, contains(PublicHost.tmdbImages));
      } else {
        expect(factory.publicClients, isEmpty);
        expect(recorder.events, isEmpty);
      }
    });
  }
}
