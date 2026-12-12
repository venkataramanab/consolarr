// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:security/src/certificate.dart';
import 'package:security/src/http/http_limits.dart';
import 'package:security/src/http/redirect_policy.dart';
import 'package:security/src/pin_key.dart';
import 'package:security/src/pin_policy.dart';
import 'package:security/src/pin_store.dart';

/// Creates every HTTP client the app uses to talk to user servers (and to
/// load their images), so all traffic obeys one trust policy.
///
/// Contract for implementations:
///  * platform trust by default; hostname verification always on;
///  * self-signed support only via trust-on-first-use pinning with a visible
///    fingerprint, mismatch blocking (`tls_pin_mismatch`) and explicit
///    re-trust (SRV-06). Pins are keyed by [PinKey] and **checked on every
///    TLS connection, before any request bytes are sent**;
///  * refuse plain http unless [ServerProfile.allowCleartext] (see
///    `CleartextPolicy`), failing with `cleartext_refused`;
///  * same-origin redirects only keep credentials (SRV-08).
///
/// This file is the ONLY place allowed to use `badCertificateCallback`
/// (enforced by the `consolarr_bad_certificate_callback` lint).
abstract interface class SecureHttpClientFactory {
  /// Returns a [Dio] configured for [profile].
  ///
  /// Credentials are attached by the caller from the `SecretStore`, never
  /// embedded in the URL.
  Dio create(ServerProfile profile);

  /// Returns a [Dio] bound to one public metadata or image [host] (see
  /// `MetadataHosts`), for the opt-in Enhanced metadata feature.
  ///
  /// Nothing of a server profile reaches it: no pin, no address, no header,
  /// key, cookie or login. Contract:
  ///  * platform trust only; a certificate it does not accept fails closed
  ///    with `tls_untrusted` (never a trust prompt, never a pin);
  ///  * `https` only, to [host] on the default port, no credentials in the
  ///    URL; anything else is refused before a connection is opened;
  ///  * no redirect leaves the origin (another host, a port, a scheme);
  ///  * read-only (`GET`/`HEAD`), the same timeouts and size limits as
  ///    [create], and only an allowlist of headers: the only credential is
  ///    `Authorization: Bearer`, and only on [PublicHost.tmdbApi].
  Dio createPublic(PublicHost host);
}

/// The production [SecureHttpClientFactory].
///
/// ## TLS mechanism
///
/// `dart:io` only calls `badCertificateCallback` for chains the platform
/// rejects, so a callback alone would miss a CA-signed impersonation of a
/// pinned server. Instead the adapter keeps one `HttpClient` per *pin state*
/// and picks it per request, after reading the [PinStore]:
///
///  * **pinned**: a client with an *empty* trust set
///    (`withTrustedRoots: false`). Every handshake therefore reaches
///    `badCertificateCallback`, which compares the SHA-256 of the presented
///    DER with the pin ([decidePin]). Only the exact pinned certificate
///    completes the handshake; anything else (self-signed or CA-valid) aborts
///    it before a single HTTP byte, so API keys never reach an impersonator.
///    The exact certificate stands in for host-name verification.
///  * **unpinned**: platform roots (plus [additionalTrustedRootsPem], for
///    tests and custom CAs). `dart:io` verifies the chain, validity and host
///    name. If it rejects, the callback only *records* the presented
///    certificate and returns `false`; the adapter then reports
///    [CertificateDecisionRequired] (or [CertificateExpired]).
///
/// Because the client is chosen per request, a pin written after the user
/// accepts applies to the next request without recreating the [Dio]; and a
/// pooled keep-alive connection can never outlive the pin state it was
/// verified under.
///
/// Typed errors are delivered in `DioException.error`; map them with
/// `appErrorFromDio`.
class DefaultSecureHttpClientFactory implements SecureHttpClientFactory {
  DefaultSecureHttpClientFactory({
    required this.pins,
    this.limits = const HttpLimits(),
    this.additionalTrustedRootsPem,
    this.publicConnect,
    this.publicTestRootsPem,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final PinStore pins;
  final HttpLimits limits;

  /// PEM bytes of extra trust anchors for *unpinned* servers. The app passes
  /// nothing; tests use it for a local CA. **Never applied to a public
  /// client**: a CA imported for a self-hosted server must not become a trust
  /// anchor for the public metadata hosts (see [publicTestRootsPem]).
  final List<int>? additionalTrustedRootsPem;

  /// Opens the TCP connection of a public client. **Tests only** (the app
  /// passes nothing): it lets a local TLS server stand in for a public host
  /// while the TLS name and the certificate check stay those of the real
  /// host. It replaces the socket, never the trust decision.
  final Future<Socket> Function(PublicHost host)? publicConnect;

  /// PEM bytes of extra trust anchors for **public** clients. **Tests only**
  /// (the app passes nothing, so public hosts get the platform roots and
  /// nothing else). Deliberately separate from [additionalTrustedRootsPem].
  final List<int>? publicTestRootsPem;
  final DateTime Function() _clock;

  @override
  Dio create(ServerProfile profile) {
    final dio = Dio(
      BaseOptions(
        baseUrl: profile.baseUri.toString(),
        connectTimeout: limits.connectTimeout,
        sendTimeout: limits.sendTimeout,
        receiveTimeout: limits.receiveTimeout,
      ),
    );
    dio.httpClientAdapter = _SecureAdapter(
      profile: profile,
      pins: pins,
      limits: limits,
      roots: additionalTrustedRootsPem,
      clock: _clock,
    );
    return dio;
  }

  @override
  Dio createPublic(PublicHost host) {
    final dio = Dio(
      BaseOptions(
        baseUrl: 'https://${host.host}',
        connectTimeout: limits.connectTimeout,
        sendTimeout: limits.sendTimeout,
        receiveTimeout: limits.receiveTimeout,
      ),
    );
    dio.httpClientAdapter = _PublicAdapter(
      host: host,
      limits: limits,
      roots: publicTestRootsPem,
      connect: publicConnect,
    );
    return dio;
  }
}

const _redirectStatuses = {301, 302, 303, 307, 308};

DioException _fail(RequestOptions options, AppError error) => DioException(
  requestOptions: options,
  error: error,
  type: DioExceptionType.unknown,
  message: error.category.code,
);

/// The total time budget of one request (all redirect hops and the body).
class _Deadline {
  _Deadline(this.budget) : _start = Stopwatch()..start();

  final Duration budget;
  final Stopwatch _start;

  Duration get remaining {
    final left = budget - _start.elapsed;
    return left.isNegative ? Duration.zero : left;
  }

  DioException error(RequestOptions options) => _fail(
    options,
    const AppError(
      ErrorCategory.timeout,
      debugDetail: 'request deadline exceeded',
    ),
  );
}

/// Enforces the size cap (declared and streamed) and the whole-request
/// deadline on one response body. Shared by the server and public adapters.
ResponseBody _limitBody(
  ResponseBody response,
  RequestOptions options,
  int maxBytes,
  _Deadline deadline,
) {
  final declared = int.tryParse(
    response.headers[Headers.contentLengthHeader]?.firstOrNull ?? '',
  );
  final tooLarge = _fail(
    options,
    const AppError(ErrorCategory.responseTooLarge),
  );
  if (declared != null && declared > maxBytes) {
    unawaited(response.stream.listen((_) {}).cancel());
    throw tooLarge;
  }

  // Counts bytes and enforces the total deadline while the body streams (a
  // slow drip keeps resetting the per-chunk receive timeout).
  final controller = StreamController<Uint8List>();
  StreamSubscription<Uint8List>? subscription;
  Timer? timer;
  void abort(Object error) {
    timer?.cancel();
    final sub = subscription;
    subscription = null;
    if (sub != null) unawaited(sub.cancel());
    if (!controller.isClosed) {
      controller.addError(error);
      unawaited(controller.close());
    }
  }

  controller.onListen = () {
    var total = 0;
    timer = Timer(deadline.remaining, () => abort(deadline.error(options)));
    subscription = response.stream.listen(
      (chunk) {
        total += chunk.length;
        if (total > maxBytes) {
          abort(tooLarge);
        } else if (!controller.isClosed) {
          controller.add(chunk);
        }
      },
      onError: (Object e, StackTrace st) {
        timer?.cancel();
        if (!controller.isClosed) controller.addError(e, st);
      },
      onDone: () {
        timer?.cancel();
        if (!controller.isClosed) unawaited(controller.close());
      },
    );
  };
  controller.onPause = () {
    subscription?.pause();
  };
  controller.onResume = () {
    subscription?.resume();
  };
  controller.onCancel = () {
    timer?.cancel();
    return subscription?.cancel();
  };

  return ResponseBody(
    controller.stream,
    response.statusCode,
    headers: response.headers,
    statusMessage: response.statusMessage,
    isRedirect: response.isRedirect,
  )..extra = {finalUriExtraKey: options.uri};
}

class _SecureAdapter implements HttpClientAdapter {
  _SecureAdapter({
    required this.profile,
    required this.pins,
    required this.limits,
    required this.roots,
    required this.clock,
  });

  final ServerProfile profile;
  final PinStore pins;
  final HttpLimits limits;
  final List<int>? roots;
  final DateTime Function() clock;

  final Map<String, IOHttpClientAdapter> _adapters = {};

  /// Last certificate presented per `host:port`, written by the callback.
  final Map<String, CertificateDetails> _presented = {};

  late final Set<String> _origins = {
    for (final u in [profile.address, profile.alternateAddress])
      if (u != null) _hostPort(u.host, u.port),
  };

  static String _hostPort(String host, int port) =>
      '${host.toLowerCase()}:$port';

  static CertificateDetails _details(X509Certificate cert) =>
      CertificateDetails(
        fingerprint: CertificateFingerprint.parse(
          sha256.convert(cert.der).toString(),
        ),
        subject: cert.subject,
        issuer: cert.issuer,
        notBefore: cert.startValidity,
        notAfter: cert.endValidity,
      );

  IOHttpClientAdapter _adapterFor(CertificateFingerprint? pinned) =>
      _adapters.putIfAbsent(
        pinned?.hex ?? '-',
        () => IOHttpClientAdapter(createHttpClient: () => _newClient(pinned)),
      );

  HttpClient _newClient(CertificateFingerprint? pinned) {
    final context = SecurityContext(withTrustedRoots: pinned == null);
    if (pinned == null && roots != null) {
      context.setTrustedCertificatesBytes(roots!);
    }
    final client = HttpClient(context: context);
    client.badCertificateCallback = (cert, host, port) {
      final details = _details(cert);
      _presented[_hostPort(host, port)] = details;
      if (pinned == null) return false;
      return decidePin(
        presented: details.fingerprint,
        pinned: pinned,
        chainValid: false,
      ).allowed;
    };
    return client;
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final maxBytes =
        options.extra[maxResponseBytesKey] as int? ?? limits.maxResponseBytes;
    // One deadline for the whole request: every hop and the body stream.
    final deadline = _Deadline(limits.requestDeadline);
    var current = options.copyWith(followRedirects: false);
    var stream = requestStream;
    var hops = 0;

    while (true) {
      final uri = current.uri;
      if (hops == 0) _checkFirstHop(current, uri);

      final response = await _send(current, uri, stream, cancelFuture).timeout(
        deadline.remaining,
        onTimeout: () => throw deadline.error(current),
      );
      final status = response.statusCode;
      final location = response.headers['location']?.firstOrNull;
      if (!_redirectStatuses.contains(status) || location == null) {
        return _limitBody(response, current, maxBytes, deadline);
      }

      unawaited(response.stream.listen((_) {}).cancel());
      if (options.extra[refuseRedirectsKey] == true) {
        Uri? to;
        try {
          to = uri.resolve(location);
        } on FormatException {
          to = null;
        }
        throw _fail(
          current,
          RedirectRefusedError(
            RedirectRefusalReason.method,
            target: to == null ? null : RedirectTargetRelation.between(uri, to),
            status: status,
          ),
        );
      }
      if (++hops > limits.maxRedirects) {
        Uri? over;
        try {
          over = uri.resolve(location);
        } on FormatException {
          over = null;
        }
        throw _fail(
          current,
          RedirectRefusedError(
            RedirectRefusalReason.tooManyHops,
            target: over == null
                ? null
                : RedirectTargetRelation.between(uri, over),
            status: status,
          ),
        );
      }
      final Uri target;
      try {
        target = uri.resolve(location);
      } on FormatException {
        throw _fail(
          current,
          RedirectRefusedError(
            RedirectRefusalReason.badLocation,
            status: status,
          ),
        );
      }
      final decision = decideRedirect(
        from: uri,
        to: target,
        status: status,
        method: current.method,
        profileHost: profile.address.host,
        allowCleartext: profile.allowCleartext,
      );
      switch (decision) {
        case RedirectRefuse(:final error):
          throw _fail(current, error);
        case RedirectFollow(:final keepHeaders, :final toGet):
          final headers = keepHeaders
              ? {...current.headers}
              : stripUnsafeHeaders(current.headers);
          if (toGet) {
            headers
              ..removeWhere((k, _) => k.toLowerCase() == 'content-type')
              ..removeWhere((k, _) => k.toLowerCase() == 'content-length');
          }
          current = current.copyWith(
            path: target.toString(),
            queryParameters: <String, dynamic>{},
            method: toGet ? 'GET' : current.method,
            headers: headers,
          );
          if (toGet) {
            current.data = null;
            stream = null;
          }
      }
    }
  }

  void _checkFirstHop(RequestOptions options, Uri uri) {
    if (!_origins.contains(_hostPort(uri.host, uri.port))) {
      throw _fail(
        options,
        const RedirectRefusedError(
          RedirectRefusalReason.firstHopOrigin,
          debugDetail: 'request to an origin other than the server',
        ),
      );
    }
    if (uri.scheme == 'http' && !profile.allowCleartext) {
      throw _fail(options, const AppError(ErrorCategory.cleartextRefused));
    }
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw _fail(options, const AppError(ErrorCategory.parseError));
    }
  }

  Future<ResponseBody> _send(
    RequestOptions options,
    Uri uri,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final key = PinKey(profileId: profile.id, host: uri.host, port: uri.port);
    CertificateFingerprint? pinned;
    try {
      pinned = uri.scheme == 'https' ? await pins.read(key) : null;
    } on Object {
      throw _fail(
        options,
        const AppError(
          ErrorCategory.networkUnreachable,
          debugDetail: 'pin store unavailable',
        ),
      );
    }
    final hostPort = _hostPort(uri.host, uri.port);
    _presented.remove(hostPort);
    try {
      return await _adapterFor(pinned)
          .fetch(options, requestStream, cancelFuture);
    } on Object catch (e) {
      final cause = e is DioException ? e.error : e;
      if (cause is HandshakeException || cause is TlsException) {
        throw _fail(options, _tlsError(key, pinned, _presented[hostPort]));
      }
      rethrow;
    }
  }

  AppError _tlsError(
    PinKey key,
    CertificateFingerprint? pinned,
    CertificateDetails? presented,
  ) {
    if (presented == null) {
      return const AppError(
        ErrorCategory.tlsUntrusted,
        debugDetail: 'TLS handshake failed',
      );
    }
    if (pinned != null) {
      return TlsPinMismatch(key: key, pinned: pinned, presented: presented);
    }
    final now = clock();
    if (presented.isExpiredAt(now) || presented.isNotYetValidAt(now)) {
      return CertificateExpired(key: key, certificate: presented);
    }
    return CertificateDecisionRequired(key: key, certificate: presented);
  }

  @override
  void close({bool force = false}) {
    for (final a in _adapters.values) {
      a.close(force: force);
    }
  }
}

/// The adapter of a public client: one host, https only, read-only, no
/// redirect off the origin, platform trust only (SET-16).
///
/// Unlike [_SecureAdapter] it has no pin store, no profile and no
/// `badCertificateCallback`: `dart:io` rejects every chain the platform
/// roots (plus [roots], for tests) do not accept, so the handshake fails
/// before a byte of the request is sent.
class _PublicAdapter implements HttpClientAdapter {
  _PublicAdapter({
    required this.host,
    required this.limits,
    required this.roots,
    required this.connect,
  });

  final PublicHost host;
  final HttpLimits limits;
  final List<int>? roots;
  final Future<Socket> Function(PublicHost host)? connect;

  /// Headers that may leave the device. Everything else (server keys, cookies,
  /// Basic credentials, custom and proxy headers) is dropped.
  static const _allowedHeaders = {
    'accept',
    'accept-encoding',
    'accept-language',
    'user-agent',
  };

  late final IOHttpClientAdapter _io = IOHttpClientAdapter(
    createHttpClient: _newClient,
  );

  HttpClient _newClient() {
    final context = SecurityContext(withTrustedRoots: true);
    if (roots != null) context.setTrustedCertificatesBytes(roots!);
    final client = HttpClient(context: context);
    final open = connect;
    if (open != null) {
      // Direct, whatever the environment's proxy settings say. `HttpClient`
      // does not upgrade a socket a factory returns, so the TLS
      // handshake (platform trust, host-name check against the real host)
      // is done here, on the socket the test opened.
      client.findProxy = (_) => 'DIRECT';
      client.connectionFactory = (uri, proxyHost, proxyPort) async =>
          ConnectionTask.fromSocket(
            open(host).then(
              (socket) => SecureSocket.secure(
                socket,
                host: host.host,
                context: context,
              ),
            ),
            () {},
          );
    }
    return client;
  }

  /// Only the allowlist, plus the user's own bearer token on the API host.
  Map<String, dynamic> _headers(Map<String, dynamic> raw) {
    final out = <String, dynamic>{};
    for (final e in raw.entries) {
      final name = e.key.toLowerCase();
      if (_allowedHeaders.contains(name)) {
        out[e.key] = e.value;
      } else if (name == 'authorization' &&
          host == PublicHost.tmdbApi &&
          e.value is String &&
          (e.value as String).startsWith('Bearer ') &&
          (e.value as String).length > 'Bearer '.length) {
        out[e.key] = e.value;
      }
    }
    return out;
  }

  static bool _secretParam(String name) {
    final n = name.toLowerCase().replaceAll(RegExp('[-_]'), '');
    return n.contains('key') || n.contains('token') || n.contains('auth');
  }

  /// Checked on **every** hop, before it is requested: a credential never
  /// travels in a URL, so a redirect to one is refused like a first request.
  void _checkQuery(RequestOptions options, Uri uri) {
    if (uri.queryParametersAll.keys.any(_secretParam)) {
      throw _fail(
        options,
        const AppError(
          ErrorCategory.parseError,
          debugDetail: 'credential in the URL',
        ),
      );
    }
  }

  void _checkFirstHop(RequestOptions options, Uri uri) {
    final method = options.method.toUpperCase();
    if (method != 'GET' && method != 'HEAD') {
      throw _fail(
        options,
        const AppError(
          ErrorCategory.parseError,
          debugDetail: 'public clients are read-only',
        ),
      );
    }
    if (uri.scheme == 'http') {
      throw _fail(options, const AppError(ErrorCategory.cleartextRefused));
    }
    if (uri.scheme != 'https') {
      throw _fail(options, const AppError(ErrorCategory.parseError));
    }
    if (!MetadataHosts.allowsRequest(host, uri)) {
      throw _fail(
        options,
        const RedirectRefusedError(
          RedirectRefusalReason.firstHopOrigin,
          debugDetail: 'request to a host other than the public host',
        ),
      );
    }
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final maxBytes =
        options.extra[maxResponseBytesKey] as int? ?? limits.maxResponseBytes;
    final deadline = _Deadline(limits.requestDeadline);
    var current = options.copyWith(
      followRedirects: false,
      headers: _headers(options.headers),
    );
    var hops = 0;

    while (true) {
      final uri = current.uri;
      if (hops == 0) _checkFirstHop(current, uri);
      _checkQuery(current, uri);

      final ResponseBody response;
      try {
        response = await _io
            .fetch(current, null, cancelFuture)
            .timeout(
              deadline.remaining,
              onTimeout: () => throw deadline.error(current),
            );
      } on Object catch (e) {
        final cause = e is DioException ? e.error : e;
        if (cause is HandshakeException || cause is TlsException) {
          throw _fail(
            current,
            const AppError(
              ErrorCategory.tlsUntrusted,
              debugDetail: 'TLS handshake failed',
            ),
          );
        }
        rethrow;
      }
      final status = response.statusCode;
      final location = response.headers['location']?.firstOrNull;
      if (!_redirectStatuses.contains(status) || location == null) {
        return _limitBody(response, current, maxBytes, deadline);
      }

      unawaited(response.stream.listen((_) {}).cancel());
      final Uri target;
      try {
        target = uri.resolve(location);
      } on FormatException {
        throw _fail(
          current,
          RedirectRefusedError(
            RedirectRefusalReason.badLocation,
            status: status,
          ),
        );
      }
      final relation = RedirectTargetRelation.between(uri, target);
      final RedirectRefusalReason? refusal;
      if (target.scheme != 'http' && target.scheme != 'https') {
        refusal = RedirectRefusalReason.scheme;
      } else if (target.scheme == 'http') {
        refusal = RedirectRefusalReason.downgrade;
      } else if (!MetadataHosts.allowsRequest(host, target)) {
        refusal = RedirectRefusalReason.offHost;
      } else if (++hops > limits.maxRedirects) {
        refusal = RedirectRefusalReason.tooManyHops;
      } else {
        refusal = null;
      }
      if (refusal != null) {
        throw _fail(
          current,
          RedirectRefusedError(refusal, target: relation, status: status),
        );
      }
      current = current.copyWith(
        path: target.toString(),
        queryParameters: <String, dynamic>{},
      );
    }
  }

  @override
  void close({bool force = false}) => _io.close(force: force);
}
