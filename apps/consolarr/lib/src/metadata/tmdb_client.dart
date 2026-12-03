// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:security/security.dart';

/// Why a TMDB call gave nothing. A closed set: nothing else about a failure
/// (status text, body, headers) is kept.
enum TmdbFailure {
  /// The token is missing, malformed, or TMDB answered 401: the user's token
  /// is not accepted.
  rejected,

  /// Offline, timeout, another status, a damaged or oversized answer.
  unavailable,
}

/// The outcome of one TMDB call: a value or a [TmdbFailure].
class TmdbResult<T> {
  const TmdbResult.ok(T this.value) : failure = null;
  const TmdbResult.fail(TmdbFailure this.failure) : value = null;

  final T? value;
  final TmdbFailure? failure;

  bool get isOk => failure == null;
}

/// One person of a cast list: public TMDB text, shown as plain text.
class TmdbCastMember {
  const TmdbCastMember({required this.name, this.character, this.photo});

  final String name;
  final String? character;

  /// A validated headshot address on the image host, or `null`.
  final Uri? photo;

  @override
  bool operator ==(Object other) =>
      other is TmdbCastMember &&
      other.name == name &&
      other.character == character &&
      other.photo == photo;

  @override
  int get hashCode => Object.hash(name, character, photo);

  /// Omits the name: a person's name is not for logs.
  @override
  String toString() => 'TmdbCastMember()';
}

/// The most cast members kept per series.
const tmdbMaxCast = 24;

/// Largest TMDB JSON answer accepted. Credits of a long series stay far
/// below it.
const tmdbMaxResponseBytes = 2 * 1024 * 1024;

/// A YouTube video key: what `trailerUri` accepts (no path or query text).
final _videoKey = RegExp(r'^[A-Za-z0-9_-]{6,32}$');

/// The TMDB API, called with the user's own read-access token.
///
/// **The token's only way out** is the `Authorization: Bearer` header built in
/// [_get], on a client from `SecureHttpClientFactory.createPublic
/// (PublicHost.tmdbApi)`: it never appears in a URL, a query, a log line or an
/// exception (every failure is mapped to a [TmdbFailure] here, and the
/// request logger writes closed route words only). The token is read from the
/// secret store for each call and is not kept in a field.
///
/// Documented endpoints only (developer.themoviedb.org):
///  * `GET /3/authentication` (Validate Key),
///  * `GET /3/find/{external_id}?external_source=tvdb_id` (Find by ID),
///  * `GET /3/tv/{series_id}/credits`,
///  * `GET /3/tv/{series_id}/videos`.
class TmdbClient {
  TmdbClient({
    required Dio dio,
    required Future<String?> Function() readToken,
    ParseRunner runner = isolateRunner,
  }) : _dio = dio,
       _readToken = readToken,
       _runner = runner;

  final Dio _dio;
  final Future<String?> Function() _readToken;
  final ParseRunner _runner;

  /// Asks TMDB whether the token is accepted. [token] tests a value that is
  /// not saved yet (the settings field); otherwise the saved one is used.
  Future<TmdbResult<void>> validateToken({String? token}) async {
    final r = await _get('3/authentication', token: token);
    if (!r.isOk) return TmdbResult<void>.fail(r.failure!);
    final ok = _parseSuccess(r.value!);
    return ok
        ? const TmdbResult<void>.ok(null)
        : const TmdbResult<void>.fail(TmdbFailure.unavailable);
  }

  /// The TMDB id of the series with TVDB id [tvdbId], or `null` when TMDB
  /// does not know it.
  Future<TmdbResult<int?>> tvIdForTvdb(int tvdbId) async {
    if (!TmdbId.valid(tvdbId)) return const TmdbResult.ok(null);
    final r = await _get(
      '3/find/$tvdbId',
      query: const {'external_source': 'tvdb_id'},
    );
    if (!r.isOk) return TmdbResult.fail(r.failure!);
    return _parsed(r.value!, _parseFindTv);
  }

  /// The cast of the latest season of TMDB series [tmdbId] (up to
  /// [tmdbMaxCast], in TMDB's billing order).
  Future<TmdbResult<List<TmdbCastMember>>> tvCast(int tmdbId) async {
    if (!TmdbId.valid(tmdbId)) return const TmdbResult.ok([]);
    final r = await _get('3/tv/$tmdbId/credits');
    if (!r.isOk) return TmdbResult.fail(r.failure!);
    return _parsed(r.value!, _parseCast);
  }

  /// The YouTube trailer of series [tmdbId]: the official one if there is
  /// one, else the first `Trailer`; `null` when there is none. Only the video
  /// key is kept (a `trailerUri` builds the address).
  Future<TmdbResult<String?>> tvTrailerKey(int tmdbId) async {
    if (!TmdbId.valid(tmdbId)) return const TmdbResult.ok(null);
    final r = await _get('3/tv/$tmdbId/videos');
    if (!r.isOk) return TmdbResult.fail(r.failure!);
    return _parsed(r.value!, _parseTrailerKey);
  }

  Future<TmdbResult<T>> _parsed<T>(
    String body,
    T Function(String) parse,
  ) async {
    try {
      return TmdbResult.ok(await parseOffIsolate<T>(_runner, body, parse));
    } on Object {
      return const TmdbResult.fail(TmdbFailure.unavailable);
    }
  }

  /// One authenticated GET. Returns the body text or a closed failure; never
  /// throws.
  Future<TmdbResult<String>> _get(
    String path, {
    Map<String, String>? query,
    String? token,
  }) async {
    final String? bearer;
    try {
      bearer = TmdbToken.normalize(token ?? await _readToken());
    } on Object {
      return const TmdbResult.fail(TmdbFailure.rejected);
    }
    // No token: no request at all.
    if (bearer == null) return const TmdbResult.fail(TmdbFailure.rejected);
    try {
      // The path is relative to the client's own base (`https://` and the
      // API host), so the host is never written here.
      final response = await _dio.get<String>(
        '/$path',
        queryParameters: query,
        options: Options(
          responseType: ResponseType.plain,
          headers: {'Authorization': 'Bearer $bearer'},
          extra: {maxResponseBytesKey: tmdbMaxResponseBytes},
        ),
      );
      return TmdbResult.ok(response.data ?? '');
    } on DioException catch (e) {
      return TmdbResult.fail(
        e.response?.statusCode == 401
            ? TmdbFailure.rejected
            : TmdbFailure.unavailable,
      );
    } on Object {
      return const TmdbResult.fail(TmdbFailure.unavailable);
    }
  }
}

// Parsers: top level, so an isolate message never carries the client.

/// The body as a JSON object; anything else is a damaged answer.
Map<String, Object?> _object(String body) {
  final v = jsonDecode(body);
  if (v is! Map) throw const FormatException('expected an object');
  return v.cast<String, Object?>();
}

bool _parseSuccess(String body) => _object(body)['success'] == true;

int? _parseFindTv(String body) {
  final results = _object(body)['tv_results'];
  if (results is! List) return null;
  for (final r in results) {
    if (r is Map && r['id'] is int && TmdbId.valid(r['id'] as int)) {
      return r['id'] as int;
    }
  }
  return null;
}

List<TmdbCastMember> _parseCast(String body) {
  final cast = _object(body)['cast'];
  if (cast is! List) return const [];
  final out = <TmdbCastMember>[];
  for (final c in cast) {
    if (c is! Map) continue;
    final name = c['name'];
    if (name is! String || name.trim().isEmpty) continue;
    final character = c['character'];
    out.add(
      TmdbCastMember(
        name: name.trim(),
        character: character is String && character.trim().isNotEmpty
            ? character.trim()
            : null,
        photo: MetadataHosts.profileImageUri(
          c['profile_path'] is String ? c['profile_path'] as String : null,
        ),
      ),
    );
    if (out.length >= tmdbMaxCast) break;
  }
  return out;
}

String? _parseTrailerKey(String body) {
  final results = _object(body)['results'];
  if (results is! List) return null;
  String? first;
  for (final v in results) {
    if (v is! Map || v['site'] != 'YouTube' || v['type'] != 'Trailer') {
      continue;
    }
    final key = v['key'];
    if (key is! String || !_videoKey.hasMatch(key)) continue;
    if (v['official'] == true) return key;
    first ??= key;
  }
  return first;
}
