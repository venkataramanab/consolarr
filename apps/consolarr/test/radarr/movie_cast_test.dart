// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/radarr/presentation/movie_detail_screen.dart';
import 'package:consolarr/src/images/public_artwork.dart';
import 'package:consolarr/src/images/public_artwork_providers.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'harness.dart';
import 'support.dart';

RadarrMovie _movie() => RadarrMovie(
  id: 7,
  title: 'Example Movie',
  sortTitle: 'example movie',
  year: 2024,
  overview: 'A fictional film.',
  monitored: true,
  hasFile: false,
  qualityProfileId: 1,
  minimumAvailability: MinimumAvailability.released,
);

RadarrCredit _credit(String name, {String? character, String? remote}) =>
    RadarrCredit(
      name: name,
      character: character,
      images: [
        ArrImage(
          type: ArrImageType.headshot,
          url: '/MediaCoverProxy/ab/$name.jpg',
          remoteUrl: remote,
        ),
      ],
    );

const _en = Locale('en');
const _v = HarnessVariant(
  size: Size(360, 1400),
  textScale: 1,
  locale: _en,
  brightness: Brightness.dark,
);

/// The movie detail screen; every public image request is recorded.
Future<List<RequestOptions>> _pump(
  WidgetTester tester,
  FakeRadarrApi api, {
  required bool enhanced,
  HarnessVariant v = _v,
}) async {
  final images = <RequestOptions>[];
  final dio = Dio(BaseOptions(baseUrl: 'https://${MetadataHosts.tmdbImages}'))
    ..httpClientAdapter = StubAdapter((o) {
      images.add(o);
      return ResponseBody.fromString('', 404);
    });
  applyVariantView(tester, v);
  await tester.pumpWidget(
    radarrApp(
      v,
      api,
      const MovieDetailScreen(movieId: 7),
      extra: [
        enhancedMetadataEnabledProvider.overrideWithValue(enhanced),
        publicArtworkSourceProvider.overrideWith(
          (ref) => enhanced ? PublicArtworkSource((_) => dio) : null,
        ),
      ],
    ),
  );
  await tester.pumpAndSettle();
  return images;
}

void main() {
  FakeRadarrApi api() => FakeRadarrApi(moviesResult: Result.ok([_movie()]))
    ..movieResult = Result.ok(_movie())
    ..creditsResult = Result.ok([
      _credit(
        'Ana Example',
        character: 'The Lead',
        remote: 'https://image.tmdb.org/t/p/original/ana_1.jpg',
      ),
      _credit('Ben Example'),
    ]);

  Future<AppLocalizations> l10n() => AppLocalizations.delegate.load(_en);

  testWidgets('off: the cast is the server\'s, its photos use no public host', (
    tester,
  ) async {
    final t = await l10n();
    final a = api();
    final images = await _pump(tester, a, enhanced: false);
    expect(a.creditsAsked, [7]);
    expect(find.text(t.castHeading), findsOneWidget);
    expect(find.text('Ana Example'), findsOneWidget);
    expect(find.text('The Lead'), findsOneWidget);
    expect(find.text('Ben Example'), findsOneWidget);
    expect(images, isEmpty);
  });

  testWidgets('on: a photo only the proxy route holds comes from the image '
      'host, once, with nothing sent but the request', (tester) async {
    final a = api()
      ..creditPhotos.addAll({
        'Ana Example': Uri.parse(
          'https://radarr.example/MediaCoverProxy/ab/x.jpg',
        ),
        'Ben Example': Uri.parse(
          'https://radarr.example/MediaCoverProxy/ab/y.jpg',
        ),
      });
    final images = await _pump(tester, a, enhanced: true);
    expect(images, hasLength(1), reason: 'Ben has no remote URL: placeholder');
    expect(images.single.uri.host, MetadataHosts.tmdbImages);
    expect(images.single.uri.path, '/t/p/w185/ana_1.jpg');
    expect(
      images.single.headers.keys.map((k) => k.toLowerCase()),
      isNot(
        anyOf(
          contains('authorization'),
          contains('x-api-key'),
          contains('cookie'),
        ),
      ),
    );
  });

  testWidgets('no cast, or a failed credit request: no section, no error', (
    tester,
  ) async {
    final t = await l10n();
    final empty = api()..creditsResult = const Result.ok([]);
    await _pump(tester, empty, enhanced: false);
    expect(find.text(t.castHeading), findsNothing);
    expect(find.text('Example Movie'), findsWidgets);

    final failing = api()
      ..creditsResult = const Result.err(AppError(ErrorCategory.timeout));
    await _pump(tester, failing, enhanced: false);
    expect(find.text(t.castHeading), findsNothing);
    expect(find.text('Example Movie'), findsWidgets);
  });

  testWidgets('accessible with a cast across the stress variants', (
    tester,
  ) async {
    await pumpMatrix(
      tester,
      (v) => radarrApp(
        v,
        api(),
        const MovieDetailScreen(movieId: 7),
        extra: [enhancedMetadataEnabledProvider.overrideWithValue(false)],
      ),
      variants: [...phone, ...stress],
      verify: (v) => expectAccessible(tester),
    );
  });
}
