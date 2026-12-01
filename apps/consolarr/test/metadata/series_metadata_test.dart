// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:arr_api/arr_api.dart';
import 'package:consolarr/features/sonarr/application/detail_providers.dart';
import 'package:consolarr/features/sonarr/presentation/detail/series_detail_screen.dart';
import 'package:consolarr/src/images/public_artwork.dart';
import 'package:consolarr/src/images/public_artwork_providers.dart';
import 'package:consolarr/src/metadata/tmdb_providers.dart';
import 'package:consolarr/src/providers.dart';
import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:security/security.dart';
import 'package:test_harness/test_harness.dart';

import '../settings/metadata_support.dart';
import '../settings/screens_support.dart';
import '../sonarr/detail_harness.dart';
import '../sonarr/fakes.dart';

const _wide = HarnessVariant(
  size: Size(360, 1400),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

/// The series detail screen with Enhanced metadata faked at the network:
/// every TMDB API request and every public image request is recorded.
class _Series {
  _Series({bool enabled = false, String? token, this.answer, int? tmdbId})
    : meta = MetadataHarness(enabled: enabled, token: token),
      api = detailApi() {
    api.detailResult = Result.ok(_detail(tmdbId));
    meta.answer = (o) => answer == null ? _default(o) : answer!(o);
  }

  final MetadataHarness meta;
  final ScriptedSonarrApi api;
  final FutureOr<ResponseBody> Function(RequestOptions)? answer;
  final launcher = FakeLauncher();

  /// Every public image request (host, path and headers).
  final images = <RequestOptions>[];

  static SonarrSeriesDetail _detail(int? tmdbId) =>
      fakeDetail(1, tmdbId: tmdbId);

  ResponseBody _default(RequestOptions o) {
    final path = o.uri.path;
    if (path.endsWith('/credits')) {
      return tmdbJson({
        'cast': [
          {
            'name': 'Test Person One',
            'character': 'Lead Role',
            'profile_path': '/aaaaAAAA1111.jpg',
          },
          {'name': 'Test Person Two', 'character': 'Second Role'},
        ],
      });
    }
    if (path.endsWith('/videos')) {
      return tmdbJson({
        'results': [
          {
            'key': 'abcDEF12345',
            'site': 'YouTube',
            'type': 'Trailer',
            'official': true,
          },
        ],
      });
    }
    if (path.contains('/find/')) {
      return tmdbJson({
        'tv_results': [
          {'id': 4242},
        ],
      });
    }
    return tmdbJson({'success': true});
  }

  Dio get _imageDio =>
      Dio(BaseOptions(baseUrl: 'https://${MetadataHosts.tmdbImages}'))
        ..httpClientAdapter = StubAdapter((o) {
          images.add(o);
          return ResponseBody.fromString('', 404);
        });

  Widget app(HarnessVariant v) => ProviderScope(
    overrides: [
      ...meta.coreOverrides,
      ...sonarrTestOverrides(api),
      detailArtworkProvider.overrideWithValue(null),
      externalLinkLauncherProvider.overrideWithValue(launcher),
      publicArtworkSourceProvider.overrideWith(
        (ref) => ref.watch(enhancedMetadataEnabledProvider)
            ? PublicArtworkSource((_) => _imageDio)
            : null,
      ),
    ],
    child: harnessApp(
      v,
      ConsolarrEffectsScope(
        reduceMotion: true,
        child: const SeriesDetailScreen(seriesId: 1),
      ),
    ),
  );
}

Future<AppLocalizations> _en() =>
    AppLocalizations.delegate.load(const Locale('en'));

Future<_Series> _pump(
  WidgetTester tester,
  _Series s, {
  HarnessVariant v = _wide,
}) async {
  applyVariantView(tester, v);
  await tester.pumpWidget(s.app(v));
  await tester.pumpAndSettle();
  return s;
}

void main() {
  testWidgets('off (the default): no TMDB request, no image request, no '
      'section, no hint', (tester) async {
    final l10n = await _en();
    final s = await _pump(tester, _Series(token: tokenCanary()));
    expect(s.meta.requests, isEmpty);
    expect(s.images, isEmpty);
    expect(s.meta.secrets.reads, isEmpty);
    expect(find.text(l10n.castHeading), findsNothing);
    expect(find.text(l10n.trailerWatch), findsNothing);
    expect(find.text(l10n.metadataHintNeedsToken), findsNothing);
    // The server's own data is all there is.
    expect(find.text('Example Show 1'), findsWidgets);
  });

  testWidgets('on without a token: one small hint, no request to the API '
      'host', (tester) async {
    final l10n = await _en();
    final s = await _pump(tester, _Series(enabled: true));
    expect(s.meta.requests, isEmpty);
    expect(find.text(l10n.metadataHintNeedsToken), findsOneWidget);
    expect(find.text(l10n.castHeading), findsNothing);
    expect(find.text('Example Show 1'), findsWidgets);
  });

  testWidgets('on with a token and only a TVDB id: find, then cast and '
      'trailer; the token only in the Authorization header', (tester) async {
    final l10n = await _en();
    final t = tokenCanary();
    final s = await _pump(tester, _Series(enabled: true, token: t));
    expect(s.meta.requests.map((r) => r.uri.path).toList()..sort(), [
      '/3/find/1001',
      '/3/tv/4242/credits',
      '/3/tv/4242/videos',
    ]);
    for (final r in s.meta.requests) {
      expect(r.method, 'GET');
      expect(r.uri.host, MetadataHosts.tmdbApi);
      expect(r.headers['Authorization'], 'Bearer $t');
      expect(r.uri.toString(), isNot(contains(t)));
      expect(r.data, isNull);
    }
    expect(find.text(l10n.castHeading), findsOneWidget);
    expect(find.text('Test Person One'), findsOneWidget);
    expect(find.text('Lead Role'), findsOneWidget);
    expect(find.text(l10n.trailerWatch), findsOneWidget);
    // The headshot comes from the image host: no token, no server header.
    expect(s.images, hasLength(1));
    expect(s.images.single.uri.host, MetadataHosts.tmdbImages);
    expect(s.images.single.uri.path, '/t/p/w185/aaaaAAAA1111.jpg');
    expect(
      s.images.single.headers.keys.map((k) => k.toLowerCase()),
      isNot(contains('authorization')),
    );
  });

  testWidgets('a TMDB id from the server is used as it is (no find)', (
    tester,
  ) async {
    final s = await _pump(
      tester,
      _Series(enabled: true, token: tokenCanary(), tmdbId: 1399),
    );
    expect(s.meta.requests.map((r) => r.uri.path).toList()..sort(), [
      '/3/tv/1399/credits',
      '/3/tv/1399/videos',
    ]);
  });

  testWidgets('the trailer opens on tap, through the existing link rules', (
    tester,
  ) async {
    final l10n = await _en();
    final s = await _pump(tester, _Series(enabled: true, token: tokenCanary()));
    expect(s.launcher.opened, isEmpty);
    await tester.tap(find.text(l10n.trailerWatch));
    await tester.pumpAndSettle();
    final uri = s.launcher.opened.single;
    expect(uri.host, ExternalHosts.youtube);
    expect(ExternalHosts.allows(uri), isTrue);
    expect(uri.queryParameters, {'v': 'abcDEF12345'});
  });

  testWidgets('401: server data only, plus a hint; nothing more is sent '
      'with the token afterwards', (tester) async {
    final l10n = await _en();
    final s = _Series(
      enabled: true,
      token: tokenCanary(),
      answer: (_) => tmdbJson({'success': false}, 401),
    );
    await _pump(tester, s);
    expect(find.text(l10n.metadataHintRejected), findsOneWidget);
    expect(find.text(l10n.castHeading), findsNothing);
    expect(find.text('Example Show 1'), findsWidgets);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    );
    expect(container.read(tmdbTokenProvider).value, TmdbTokenStatus.rejected);
    final before = s.meta.requests.length;
    // Look the series up again (same app session): the refused token is not
    // used again.
    container.invalidate(
      tmdbSeriesExtrasProvider((tmdbId: null, tvdbId: 1001)),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.metadataHintRejected), findsOneWidget);
    expect(s.meta.requests, hasLength(before));
  });

  testWidgets('TMDB down: nothing shown, no hint, server data intact', (
    tester,
  ) async {
    final l10n = await _en();
    final s = _Series(
      enabled: true,
      token: tokenCanary(),
      answer: (_) => tmdbJson({}, 503),
    );
    await _pump(tester, s);
    expect(find.text(l10n.castHeading), findsNothing);
    expect(find.text(l10n.metadataHintRejected), findsNothing);
    expect(find.text(l10n.metadataHintNeedsToken), findsNothing);
    expect(find.text('Example Show 1'), findsWidgets);
  });

  testWidgets('loaded state is accessible across the stress variants', (
    tester,
  ) async {
    await pumpMatrix(
      tester,
      (v) => _Series(enabled: true, token: tokenCanary(), tmdbId: 1399).app(v),
      variants: stress,
      verify: (v) => expectAccessible(tester),
    );
  });

  testWidgets('hint states are accessible across the stress variants', (
    tester,
  ) async {
    await pumpMatrix(
      tester,
      (v) => _Series(enabled: true).app(v),
      variants: stress,
      verify: (v) => expectAccessible(tester),
    );
  });

  test('the hosts a detail screen can reach are the closed list', () {
    expect(MetadataHosts.all, hasLength(3));
  });

  test('public clients are created lazily (nothing at provider read)', () {
    final created = <PublicHost>[];
    final c = ProviderContainer(
      overrides: [
        secureHttpClientFactoryProvider.overrideWithValue(_Recording(created)),
        enhancedMetadataEnabledProvider.overrideWithValue(false),
      ],
    );
    addTearDown(c.dispose);
    expect(c.read(tmdbClientProvider), isNull);
    expect(c.read(publicArtworkSourceProvider), isNull);
    expect(created, isEmpty);
  });
}

class _Recording implements SecureHttpClientFactory {
  _Recording(this.created);

  final List<PublicHost> created;

  @override
  Dio create(ServerProfile profile) => throw UnimplementedError();

  @override
  Dio createPublic(PublicHost host) {
    created.add(host);
    return Dio();
  }
}
