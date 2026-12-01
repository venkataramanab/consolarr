// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/shared/logging/route_shape.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:observability/observability.dart';
import 'package:security/security.dart';

/// `RequestOptions.extra` flag the artwork loader sets on every attempt of one
/// image (the listed file, its resized variant, the fallbacks): a 404 of such
/// an attempt is not logged by the interceptor, the loader logs the whole
/// attempt once ([LoggingInterceptor.artworkMissing]).
const artworkChainKey = 'consolarr.artwork.chain';

/// Logs each request of a server connection as a route shape plus a status or
/// an [ErrorCategory], nothing else (SET-04 diagnostics).
///
/// * Success, at debug: `GET api·v3·movie·{id} -> 200, 12ms`.
/// * Failure, at warning: `GET api·v3·movie failed category=auth_failed
///   status=401, 12ms`.
/// * A refused redirect adds the rule that fired, from closed enums:
///   `GET MediaCover·{id}·poster_jpg failed category=redirect_refused
///   reason=downgrade target=same_host status=302, 40ms`.
///
/// Routes join their segments with `·` and contain only words from a closed
/// vocabulary (see [routeShape]): the diagnostics scrubber would turn a `/`
/// path or a dotted name into `[REDACTED]`, so a line never has either.
///
/// What it never touches: the host, port, userinfo, query string, headers,
/// request or response bodies, titles or credentials. It reads only the method,
/// the path (reduced by [routeShape]), the status code and the clock, so it
/// is cheap enough to stay attached to every connection.
class LoggingInterceptor extends Interceptor {
  LoggingInterceptor(
    this._logger, {
    this.pathPrefix = '',
    this.kind,
    this.serverId,
    this.publicHost,
    Set<String>? announcedProxyServers,
    int Function()? nowMs,
  }) : _announcedProxyServers = announcedProxyServers ?? <String>{},
       _nowMs = nowMs ?? _stopwatchMs;

  final AppLogger _logger;

  /// The server's path prefix, removed from logged routes.
  final String pathPrefix;

  /// The service this connection talks to, for the one line about artwork the
  /// server cannot serve to an API key. A closed enum, never a name or host.
  final ServiceKind? kind;

  /// The id of the server, only as a key for the once-per-session line below;
  /// it is never logged.
  final String? serverId;

  /// Set on the client of a public metadata or image host (never on a server
  /// connection): its lines start with `public` and the host's closed code
  /// (`public tmdb_images GET t·p·w500·{seg} -> 200`), so they are told apart
  /// from requests to the user's server. The host name itself is never
  /// logged.
  final PublicHost? publicHost;

  /// The servers whose proxy line was already logged, held by the caller for
  /// the whole app session so a rebuilt interceptor does not log it again.
  final Set<String> _announcedProxyServers;
  final int Function() _nowMs;
  bool _proxyAnnounced = false;

  static final Stopwatch _stopwatch = Stopwatch()..start();
  static int _stopwatchMs() => _stopwatch.elapsedMilliseconds;

  static const _startKey = 'consolarr.log.start';
  static const _methods = {'GET', 'POST', 'PUT', 'DELETE', 'PATCH', 'HEAD'};

  /// The interceptor attached to [dio], or `null`. Lets the artwork loader log
  /// a rejected image without every call site passing a logger along.
  static LoggingInterceptor? of(Dio dio) {
    for (final i in dio.interceptors) {
      if (i is LoggingInterceptor) return i;
    }
    return null;
  }

  /// Debug lines are only worth building when something would keep them.
  bool get _wantsDebug =>
      _logger.minLevel == LogLevel.debug ||
      (_logger.diagnostics?.enabled ?? false);

  /// Artwork is fetched in bulk (a poster per row): its successes are not
  /// logged, and a missing image (404) is only a debug line.
  static bool _isArtwork(String shape) {
    final root = shape.split(routeSeparator).first;
    return root == 'MediaCover' ||
        shape.startsWith(_publicImageShape) ||
        root == 'MediaCoverProxy' ||
        shape.startsWith(_apiCoverShape);
  }

  /// The shape every image of the public image host starts with.
  static final _publicImageShape = ['t', 'p'].join(routeSeparator);

  /// The shape of the API-key route every cover request now goes through.
  static final _apiCoverShape = [
    'api',
    'v3',
    'mediacover',
  ].join(routeSeparator);

  String _shape(RequestOptions o) =>
      routeShape(o.uri.path, pathPrefix: pathPrefix);

  String get _publicTag =>
      publicHost == null ? '' : 'public ${publicHost!.code} ';

  String _route(RequestOptions o) =>
      '$_publicTag${_method(o.method)} '
      '${routeShape(o.uri.path, pathPrefix: pathPrefix)}';

  static String _method(String m) {
    final upper = m.toUpperCase();
    return _methods.contains(upper) ? upper : 'REQUEST';
  }

  int _elapsed(RequestOptions o) {
    final start = o.extra[_startKey];
    return start is int ? _nowMs() - start : 0;
  }

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.extra[_startKey] = _nowMs();
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    final o = response.requestOptions;
    if (_wantsDebug && !_isArtwork(_shape(o))) {
      _logger.debug(
        '${_route(o)} -> ${response.statusCode ?? 0}, ${_elapsed(o)}ms',
      );
    }
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final o = err.requestOptions;
    // Cancelling is the caller's choice (a list scrolled away), not a failure.
    if (err.type == DioExceptionType.cancel) {
      handler.next(err);
      return;
    }
    final error = appErrorFromDio(err);
    final category = error.category.code;
    // A refused redirect says which rule fired: closed enums and the numeric
    // redirect status only, never the Location, a host, a path or a query.
    final refused = error is RedirectRefusedError ? error : null;
    final status = err.response?.statusCode ?? refused?.status;
    final line =
        '${_route(o)} failed category=$category'
        '${refused == null ? '' : ' reason=${refused.reason.code}'}'
        '${refused?.target == null ? '' : ' target=${refused!.target!.code}'}'
        '${status == null ? '' : ' status=$status'}, ${_elapsed(o)}ms';
    if (_isArtwork(_shape(o)) && status == 404) {
      if (o.extra[artworkChainKey] != true && _wantsDebug) _logger.debug(line);
    } else {
      _logger.warning(line);
    }
    handler.next(err);
  }

  /// An artwork response that was not a supported image (an HTML login page,
  /// a proxy error, an empty body). Logs the route, the status and a coarse
  /// body type; never the URL, query or the server's own text.
  void artworkRejected(
    Uri uri, {
    required int? status,
    required String? contentType,
    required bool isEmpty,
  }) {
    final type = isEmpty
        ? 'empty'
        : (contentType ?? '').toLowerCase().contains('html')
        ? 'html'
        : (contentType ?? '').toLowerCase().contains('json')
        ? 'json'
        : 'other';
    _logger.warning(
      'artwork $_publicTag'
      'GET ${routeShape(uri.path, pathPrefix: pathPrefix)} rejected '
      'category=not_an_image status=${status ?? 0} type=$type',
    );
  }

  /// Every candidate of one artwork image answered 404 (for example a poster
  /// and its resized variant): one debug line for the whole attempt, with the
  /// route of the first candidate and how many were tried.
  void artworkMissing(Uri uri, {required int tried}) {
    if (!_wantsDebug) return;
    _logger.debug(
      'artwork $_publicTag'
      'GET ${routeShape(uri.path, pathPrefix: pathPrefix)} missing '
      'category=not_found status=404 tried=$tried',
    );
  }

  /// An image that only the server's UI route serves (a lookup result that is
  /// not added yet, a cast photo) was not requested: it cannot be loaded with
  /// an API key. One info line per server and app session, from closed values.
  void artworkProxyUnavailable() {
    if (_proxyAnnounced) return;
    _proxyAnnounced = true;
    final id = serverId;
    if (id != null && !_announcedProxyServers.add(id)) return;
    final k = kind;
    _logger.info(
      'artwork_proxy_unavailable${k == null ? '' : ' kind=${k.name}'}',
    );
  }
}
