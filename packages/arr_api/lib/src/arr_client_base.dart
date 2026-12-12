// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:arr_api/src/arr_api.dart';
import 'package:arr_api/src/arr_common.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:security/security.dart';

// The shared helper lives in `core`; the names below stay for call sites.
export 'package:core/core.dart' show ParseRunner;

Future<T> isolateParseRunner<T>(T Function() computation) =>
    isolateRunner(computation);

/// Bodies larger than this are parsed off the UI isolate.
const arrIsolateThresholdBytes = isolateThresholdBytes;

/// Runs [parse] on [body], off the UI isolate when the body is large. A thin
/// delegate of `parseOffIsolate` in `core` (same rules: top level, [parse] a
/// top-level function or static tear-off).
Future<T> decodeOffIsolate<T>(
  ParseRunner runner,
  String body,
  T Function(String body) parse,
) => parseOffIsolate(runner, body, parse);

/// Parses a JSON array body into rows with [parse], off the UI isolate when
/// the body is large. Same rules as [decodeOffIsolate]: top level, [parse]
/// must be a static tear-off.
Future<ParsedRows<T>> decodeRowsOffIsolate<T>(
  ParseRunner runner,
  String body,
  T Function(Map<String, Object?> json) parse,
) => body.length > arrIsolateThresholdBytes
    ? runner(() => parseArrList(jsonDecode(body), parse))
    : Future.value(parseArrList(jsonDecode(body), parse));

/// What Sonarr and Radarr clients share: URL building under a path prefix,
/// the GET helper, artwork URLs and the profile/folder/tag lists (the `v3`
/// APIs of both services are identical there).
///
/// The [Dio] comes from `SecureHttpClientFactory`, already carries auth
/// headers and has `baseUrl` set to the profile's base URI. Paths are
/// relative; the client builds absolute URIs itself so a prefix such as
/// `/sonarr` is always preserved.
abstract class ArrClientBase implements ArrApi {
  ArrClientBase({required this.dio, ParseRunner? parseRunner})
    : runner = parseRunner ?? isolateParseRunner;

  /// Bodies larger than this are parsed off the UI isolate.
  static const isolateThresholdBytes = arrIsolateThresholdBytes;

  /// Oldest supported major version (Sonarr and Radarr v3).
  static const minMajorVersion = 3;

  /// `Options.extra` for every write (PUT, POST, DELETE): the secure adapter
  /// fails a redirect instead of following it. Followed, a 301, 302 or 303
  /// turns the write into a body-less GET whose 200 would read as success
  /// although the server changed nothing.
  static const refuseRedirects = <String, Object?>{refuseRedirectsKey: true};

  final Dio dio;
  final ParseRunner runner;

  Uri get base => Uri.parse(dio.options.baseUrl);

  Uri uri(String relativePath) {
    final b = base;
    final prefix = [...b.pathSegments.where((s) => s.isNotEmpty)];
    return b.replace(
      pathSegments: [...prefix, ...relativePath.split('/')],
      query: null,
    );
  }

  Future<String> getText(String path) async {
    final response = await dio.getUri<String>(
      uri(path),
      options: Options(responseType: ResponseType.plain),
    );
    return response.data ?? '';
  }

  /// Runs [body], mapping every failure to a typed [AppError].
  Future<Result<T>> guard<T>(Future<T> Function() body) async {
    try {
      return Result.ok(await body());
    } on FormatException {
      return const Result.err(AppError(ErrorCategory.parseError));
    } on Object catch (e) {
      return Result.err(appErrorFromDio(e));
    }
  }

  Future<Result<List<T>>> _list<T>(
    String path,
    T Function(Map<String, Object?> json) parse,
  ) => guard(() async {
    final parsed = await decodeRowsOffIsolate(
      runner,
      await getText(path),
      parse,
    );
    return parsed.items;
  });

  @override
  Future<Result<List<ArrQualityProfile>>> qualityProfiles() =>
      _list('api/v3/qualityprofile', ArrQualityProfile.fromJson);

  @override
  Future<Result<List<ArrRootFolder>>> rootFolders() =>
      _list('api/v3/rootfolder', ArrRootFolder.fromJson);

  @override
  Future<Result<List<ArrTag>>> tags() => _list('api/v3/tag', ArrTag.fromJson);

  /// The server-relative artwork URL of the first [images] entry of [type].
  /// Never contains credentials and never points at another host.
  ///
  /// A poster that is missing (or has no usable URL) falls back to the
  /// `cover`, then the `banner`, then the `fanart` entry, so a title without a
  /// poster still shows some artwork. Other types do not fall back.
  Uri? artworkUriFor(List<ArrImage> images, ArrImageType type) {
    final exact = _artworkUriOfType(images, type);
    if (exact != null || type != ArrImageType.poster) return exact;
    for (final fallback in _posterFallbacks) {
      final uri = _artworkUriOfType(images, fallback);
      if (uri != null) return uri;
    }
    return null;
  }

  /// The artwork of embedded media (a history record's series or movie, a
  /// calendar entry), whose image URLs the server leaves as the metadata
  /// source's absolute address (only its library endpoints get local
  /// `/MediaCover/` paths).
  ///
  /// An item without any poster, cover, banner or fanart entry gives `null`
  /// (no request at all). A server-relative image is mapped as
  /// [artworkUriFor] does. Otherwise, when [mediaId] is positive, the server's
  /// own API route `api/v3/mediacover/{mediaId}/{type}.jpg` is built for the
  /// first type present in the order poster, cover, banner, fanart (same
  /// host, same base path, same API-key header). An absolute address is never
  /// returned or read.
  Uri? posterUriFor(List<ArrImage> images, int? mediaId) {
    final relative = artworkUriFor(images, ArrImageType.poster);
    if (relative != null) return relative;
    if (mediaId == null || mediaId <= 0) return null;
    for (final type in _embeddedOrder) {
      if (images.any((image) => image.type == type)) {
        // One literal per file name, so the route words stay visible to the
        // log vocabulary scan.
        return switch (type) {
          ArrImageType.cover => uri('api/v3/mediacover/$mediaId/cover.jpg'),
          ArrImageType.banner => uri('api/v3/mediacover/$mediaId/banner.jpg'),
          ArrImageType.fanart => uri('api/v3/mediacover/$mediaId/fanart.jpg'),
          _ => uri('api/v3/mediacover/$mediaId/poster.jpg'),
        };
      }
    }
    return null;
  }

  static const _embeddedOrder = [
    ArrImageType.poster,
    ArrImageType.cover,
    ArrImageType.banner,
    ArrImageType.fanart,
  ];

  static const _posterFallbacks = [
    ArrImageType.cover,
    ArrImageType.banner,
    ArrImageType.fanart,
  ];

  Uri? _artworkUriOfType(List<ArrImage> images, ArrImageType type) {
    for (final image in images) {
      if (image.type != type) continue;
      final raw = image.url;
      if (raw == null || raw.isEmpty) continue;
      final parsed = Uri.tryParse(raw);
      // Only server-relative paths: never an absolute (third-party) URL.
      if (parsed == null || parsed.hasScheme || parsed.hasAuthority) continue;
      if (!parsed.path.startsWith('/')) continue;

      final b = base;
      final prefix = b.path.endsWith('/')
          ? b.path.substring(0, b.path.length - 1)
          : b.path;
      final withPrefix =
          prefix.isNotEmpty &&
              (parsed.path == prefix || parsed.path.startsWith('$prefix/'))
          ? parsed.path
          : '$prefix${parsed.path}';
      final path = _apiKeyCoverPath(withPrefix, prefix);
      final query = {
        for (final e in parsed.queryParameters.entries)
          if (!_isSecretParam(e.key)) e.key: e.value,
      };
      return b.replace(
        path: path,
        queryParameters: query.isEmpty ? null : query,
      );
    }
    return null;
  }

  /// The last `MediaCover/{id}/{file}` tail of a UI route (the segment matched
  /// case-insensitively, exactly two segments after it) as the API-key route
  /// `api/v3/mediacover/{id}/{file}`, keeping everything before it.
  ///
  /// The server puts the UI route in the image `url`, and that route accepts
  /// the login cookie only: an API-key request gets a redirect to the login
  /// page. The `api/v3/mediacover` route takes `X-Api-Key`, serves the base
  /// size when a resized file is missing and never redirects. Any other path
  /// (`MediaCoverProxy`, a route already on the API) is returned unchanged.
  static String _apiKeyCoverPath(String path, String prefix) {
    final segments = path.split('/');
    final i = segments.lastIndexWhere((s) => s.toLowerCase() == 'mediacover');
    // Exactly `{id}/{file}` after the last MediaCover segment, both present.
    if (i < 0 || segments.length - i != 3) return path;
    if (segments[i + 1].isEmpty || segments[i + 2].isEmpty) return path;
    // Only the server's own prefix may precede it, once or doubled: a
    // lookalike path, or a route already on the API, is returned unchanged.
    final before = segments.take(i).join('/');
    final prefixed = prefix.isEmpty
        ? before.isEmpty
        : before.isEmpty ||
              RegExp('^(${RegExp.escape(prefix)})+\$').hasMatch(before);
    if (!prefixed) return path;
    return [
      ...segments.take(i),
      'api',
      'v3',
      'mediacover',
      segments[i + 1],
      segments[i + 2],
    ].join('/');
  }

  static bool _isSecretParam(String name) {
    final n = name.toLowerCase().replaceAll(RegExp('[-_]'), '');
    return n.contains('key') || n.contains('token') || n.contains('auth');
  }
}

/// Whether [uri] is a `MediaCoverProxy` image: the UI-only route for lookup
/// results that are not added yet and cast photos. It has no API-key
/// equivalent, so with authentication enabled it cannot be loaded with an
/// API key and must not be requested.
bool isMediaCoverProxyUri(Uri uri) =>
    uri.pathSegments.contains('MediaCoverProxy');

/// The resized variant (`poster-500.jpg`, `poster-250.jpg`) next to a plain
/// served poster `.../api/v3/mediacover/<id>/poster.jpg`, without the query, or
/// `null` for any other URL. Radarr writes these two heights for every poster
/// (`MediaCoverService.EnsureResizedCovers`: 500 and 250 for posters); the
/// loader tries one when the plain file answers 404.
Uri? posterSizeVariantUri(Uri poster, int height) {
  if (height != 500 && height != 250) return null;
  final segments = poster.pathSegments;
  if (segments.length < 3 ||
      segments[segments.length - 1] != 'poster.jpg' ||
      segments[segments.length - 3] != 'mediacover') {
    return null;
  }
  return Uri(
    scheme: poster.scheme,
    host: poster.host,
    port: poster.hasPort ? poster.port : null,
    pathSegments: [...segments.take(segments.length - 1), 'poster-$height.jpg'],
  );
}

/// The public image to load **instead of** the server's own route, for the
/// opt-in Enhanced metadata setting; `null` when there is none.
///
/// Only an image whose server route is the UI-only `MediaCoverProxy` (a
/// lookup result that is not added yet, a cast photo) qualifies: the server
/// cannot serve it to an API key, and every other image keeps loading through
/// the user's server. The address is the server's `remoteUrl`, accepted only
/// when `MetadataHosts.imageUri` says it is an https image file on one of the
/// image hosts.
///
/// Only an entry of the **same cover type** is used. Unlike the server route
/// ([ArrClientBase.artworkUriFor]) there is no fallback from a poster to a
/// banner or fanart: a wide image in a poster slot is wrong, so the
/// placeholder shows instead.
///
/// A raster image of the TMDB image host is fetched as a sized variant, not
/// as `original` (see [publicImageSize]).
Uri? publicArtworkUriFor(List<ArrImage> images, ArrImageType type) {
  for (final image in images) {
    if (image.type != type) continue;
    final route = Uri.tryParse(image.url ?? '');
    if (route == null || !isMediaCoverProxyUri(route)) continue;
    final remote = MetadataHosts.imageUri(image.remoteUrl);
    if (remote == null) continue;
    final size = publicImageSize(type);
    return size == null ? remote : MetadataHosts.sizedImageUri(remote, size);
  }
  return null;
}

/// The TMDB size segment fetched for [type]: `w500` for posters and covers,
/// `w780` for backdrops (fanart and banners), `w185` for headshots, none for
/// an unknown type. All are listed by the image host's configuration.
String? publicImageSize(ArrImageType type) => switch (type) {
  ArrImageType.poster || ArrImageType.cover => 'w500',
  ArrImageType.fanart || ArrImageType.banner => 'w780',
  ArrImageType.headshot => 'w185',
  ArrImageType.unknown => null,
};
