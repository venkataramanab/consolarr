// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/shared/logging/log_events.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observability/observability.dart';
import 'package:security/security.dart';

List<String> _lines(DiagnosticsLog d) => [
  for (var i = 0; i < d.length; i++) d.entryAt(i).message,
];

String _log(AppError? error) {
  final diagnostics = DiagnosticsLog()
    ..enabled = true
    ..level = LogLevel.debug;
  logConnectionTest(
    AppLogger(diagnostics: diagnostics, sink: (_, _) {}),
    ServiceKind.qbittorrent,
    error,
  );
  return _lines(diagnostics).single;
}

void _expectStrictClean(String line) {
  for (final c in ['/', '.', ':']) {
    expect(line, isNot(contains(c)), reason: 'line has "$c": $line');
  }
  expect(const DiagnosticsScrubber().scrub(line), line);
  expect(line, isNot(contains('REDACTED')));
}

void main() {
  test('a login answered elsewhere logs its reason and passes the strict '
      'scrubber', () {
    final line = _log(
      const RedirectRefusedError(RedirectRefusalReason.answeredElsewhere),
    );
    expect(
      line,
      'connection_test kind=qbittorrent result=redirect_refused '
      'reason=answered_elsewhere',
    );
    _expectStrictClean(line);
  });

  test('every reason gives a clean connection test line', () {
    for (final reason in RedirectRefusalReason.values) {
      final line = _log(RedirectRefusedError(reason));
      expect(line, contains('reason=${reason.code}'));
      _expectStrictClean(line);
    }
  });

  test('errors without a reason keep their line', () {
    expect(
      _log(const AppError(ErrorCategory.authFailed)),
      'connection_test kind=qbittorrent result=auth_failed',
    );
    expect(_log(null), 'connection_test kind=qbittorrent result=ok');
  });
}
