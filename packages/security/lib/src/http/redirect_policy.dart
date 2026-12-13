// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:core/core.dart';

/// What to do with one redirect response (SRV-08).
sealed class RedirectDecision {
  const RedirectDecision();
}

/// Follow the redirect.
final class RedirectFollow extends RedirectDecision {
  const RedirectFollow({required this.keepHeaders, required this.toGet});

  /// Same origin: request headers (credentials) may be forwarded. Otherwise
  /// only [stripUnsafeHeaders] output is sent.
  final bool keepHeaders;

  /// The follow-up request becomes a body-less GET.
  final bool toGet;
}

/// Refuse with a typed, user-explainable error.
final class RedirectRefuse extends RedirectDecision {
  const RedirectRefuse(this.error);
  final AppError error;
}

/// Why a redirect or the first request was refused. A closed set: the wire
/// [code] is the only thing a log line may carry about the refusal.
enum RedirectRefusalReason {
  /// An https response redirected to http.
  downgrade('downgrade'),

  /// The target is neither http nor https.
  scheme('scheme'),

  /// An http target on a host other than the profile's.
  crossHostCleartext('cross_host_cleartext'),

  /// A non GET/HEAD request met a status other than 301, 302 or 303, or a
  /// request that refuses every redirect (`refuseRedirectsKey`) met one.
  method('method'),

  /// More redirect hops than the limit allows.
  tooManyHops('too_many_hops'),

  /// The `Location` header could not be parsed.
  badLocation('bad_location'),

  /// The request itself targeted an origin other than the server's.
  firstHopOrigin('first_hop_origin'),

  /// A login or session handshake was answered by another origin than the
  /// server's own (after a redirect), so nothing from it may be kept.
  answeredElsewhere('answered_elsewhere'),

  /// A public metadata client was redirected to another origin (host, port
  /// or scheme): public clients never leave their one host.
  offHost('off_host');

  const RedirectRefusalReason(this.code);

  /// Stable snake_case identifier, safe to log.
  final String code;
}

/// Whether the redirect target is on the host that issued the redirect. Only
/// this comparison is kept, never the host itself.
enum RedirectTargetRelation {
  sameHost('same_host'),
  otherHost('other_host');

  const RedirectTargetRelation(this.code);

  /// Stable snake_case identifier, safe to log.
  final String code;

  /// Compares the hosts of [from] and [to] (case-insensitive).
  static RedirectTargetRelation between(Uri from, Uri to) =>
      from.host.isNotEmpty && from.host.toLowerCase() == to.host.toLowerCase()
      ? sameHost
      : otherHost;
}

/// An [AppError] of category `redirect_refused` that says which rule fired.
///
/// Carries closed enums and the numeric redirect status only: never the
/// `Location`, a host, a path or a query.
class RedirectRefusedError extends AppError {
  const RedirectRefusedError(
    this.reason, {
    this.target,
    this.status,
    super.debugDetail,
  }) : super(ErrorCategory.redirectRefused);

  final RedirectRefusalReason reason;

  /// Absent when there is no redirect target to compare (an unparsable
  /// `Location`, or the first request).
  final RedirectTargetRelation? target;

  /// The redirect status (301, 302, ...), absent for the first request.
  final int? status;

  @override
  bool operator ==(Object other) =>
      other is RedirectRefusedError &&
      other.reason == reason &&
      other.target == target &&
      other.status == status &&
      other.debugDetail == debugDetail;

  @override
  int get hashCode =>
      Object.hash(category, reason, target, status, debugDetail);
}

RedirectRefuse _refuse(
  RedirectRefusalReason reason,
  Uri from,
  Uri to,
  int status,
) => RedirectRefuse(
  RedirectRefusedError(
    reason,
    target: RedirectTargetRelation.between(from, to),
    status: status,
  ),
);

/// Decides a redirect from [from] to [to].
///
/// * only http(s) targets;
/// * https to http is never followed;
/// * an http target must be the profile's own host and the server must have
///   the cleartext opt-in;
/// * same scheme, host and port keeps headers, anything else is followed with
///   credentials stripped;
/// * non GET/HEAD requests follow only 301/302/303 (as body-less GET).
RedirectDecision decideRedirect({
  required Uri from,
  required Uri to,
  required int status,
  required String method,
  required String profileHost,
  required bool allowCleartext,
}) {
  if (to.scheme != 'http' && to.scheme != 'https') {
    return _refuse(RedirectRefusalReason.scheme, from, to, status);
  }
  if (from.scheme == 'https' && to.scheme == 'http') {
    return _refuse(RedirectRefusalReason.downgrade, from, to, status);
  }
  if (to.scheme == 'http') {
    if (to.host.toLowerCase() != profileHost.toLowerCase()) {
      return _refuse(
        RedirectRefusalReason.crossHostCleartext,
        from,
        to,
        status,
      );
    }
    if (!allowCleartext) {
      return const RedirectRefuse(AppError(ErrorCategory.cleartextRefused));
    }
  }
  final upper = method.toUpperCase();
  final safe = upper == 'GET' || upper == 'HEAD';
  if (!safe && status != 301 && status != 302 && status != 303) {
    return _refuse(RedirectRefusalReason.method, from, to, status);
  }
  final sameOrigin =
      from.scheme == to.scheme &&
      from.host.toLowerCase() == to.host.toLowerCase() &&
      from.port == to.port;
  return RedirectFollow(keepHeaders: sameOrigin, toGet: !safe);
}

const _safeHeaders = {
  'accept',
  'accept-encoding',
  'user-agent',
  'content-type',
};

/// Copy of [headers] with everything but a small allowlist removed
/// (Authorization, Cookie, API keys and custom headers must never follow a
/// cross-origin redirect).
Map<String, dynamic> stripUnsafeHeaders(Map<String, dynamic> headers) => {
  for (final e in headers.entries)
    if (_safeHeaders.contains(e.key.toLowerCase())) e.key: e.value,
};
