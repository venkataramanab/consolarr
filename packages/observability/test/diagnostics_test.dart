// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:observability/observability.dart';
import 'package:test/test.dart';

import 'fake_tokens.dart';

/// Fake secrets, hosts, titles and magnet links that must never leave the app
/// in a diagnostics bundle (RFC 5737 addresses and `.example` names only).
final fakeToken = ['abcd', '1234', 'canary', 'token'].join();
final _canaries = [
  'hunter2-canary',
  'nas.private.example',
  '192.0.2.77',
  '2001:db8::77',
  'alice-the-admin',
  'Fake Show Title S01E01',
  'magnet:?xt=urn:btih:${fakeHex40}&dn=Fake+Movie',
  '/storage/emulated/0/Download/Fake Movie 2020.mkv',
  r'C:\Users\alice\Videos\fake.mkv',
  fakeToken,
  'canary-cookie-value',
  'fake.user@mail.example',
];

const _info = DiagnosticsInfo(
  appVersion: '0.1.0+1',
  buildMode: 'release',
  platform: 'Android API 34',
  locale: 'en',
);

List<String> _dirtyLines() => [
  'GET https://alice-the-admin:hunter2-canary@nas.private.example:8989/api/v3/series?apikey=${fakeToken} failed',
  'connect to 192.0.2.77:8080 and [2001:db8::77]:80 refused',
  'loading "Fake Show Title S01E01" failed',
  'title=Fake Show Title S01E01 user=alice-the-admin',
  'added magnet:?xt=urn:btih:${fakeHex40}&dn=Fake+Movie',
  'file /storage/emulated/0/Download/Fake Movie 2020.mkv missing',
  r'file C:\Users\alice\Videos\fake.mkv missing',
  'Cookie: SID=canary-cookie-value',
  'X-Custom-Auth-Thing: ${fakeToken}',
  'contact fake.user@mail.example',
];

void main() {
  group('DiagnosticsScrubber', () {
    const scrubber = DiagnosticsScrubber(
      knownValues: [
        'alice-the-admin',
        'Fake Show Title S01E01',
        'hunter2-canary',
      ],
    );

    test('removes every canary from dirty lines', () {
      final out = _dirtyLines().map(scrubber.scrub).join('\n');
      for (final c in _canaries) {
        expect(out, isNot(contains(c)), reason: c);
      }
    });

    test('keeps ordinary diagnostic text and times', () {
      expect(
        scrubber.scrub('12:30:45 refresh finished with 3 errors (timeout)'),
        '12:30:45 refresh finished with 3 errors (timeout)',
      );
    });

    test('is idempotent', () {
      for (final l in _dirtyLines()) {
        final once = scrubber.scrub(l);
        expect(scrubber.scrub(once), once);
      }
    });

    test('removes single-label host:port and mixed-case host names', () {
      const cases = {
        'connect to nas:8989 refused': 'nas:8989',
        'connect to NAS-Box:8989 refused': 'NAS-Box:8989',
        'host Seedbox01:443 timed out': 'Seedbox01:443',
        'resolve Media.Home.Example failed': 'Media.Home.Example',
        'resolve NAS.EXAMPLE.COM failed': 'NAS.EXAMPLE.COM',
      };
      for (final e in cases.entries) {
        final out = scrubber.scrub(e.key);
        expect(out, isNot(contains(e.value)), reason: e.key);
        expect(scrubber.scrub(out), out, reason: 'idempotent: ${e.key}');
      }
    });

    test('removes bare hex and base32 runs of 16+ characters', () {
      final passkeys = [
        fakeHex32.substring(0, 16),
        fakeHex32.substring(0, 8).toUpperCase() + 'cafe0123',
        fakeHex40.substring(0, 26),
        fakeBase32.substring(0, 16),
        'jbswy3dpehpk3pxp',
        ['MFRGGZDF', 'MZTWQ2LK', 'NNWG23TP'].join(),
      ];
      for (final p in passkeys) {
        expect(scrubber.scrub('announce passkey $p ok'), isNot(contains(p)));
      }
    });

    test('keeps short ids, times and long plain words', () {
      for (final t in [
        'retry 3 of 5 at 12:30:45',
        'build 0123abcd',
        'internationalization failed',
      ]) {
        expect(scrubber.scrub(t), t);
      }
    });

    test('known values are removed case-insensitively', () {
      expect(
        scrubber.scrub('user ALICE-THE-ADMIN logged'),
        isNot(contains('ALICE')),
      );
    });
  });

  group('DiagnosticsLog', () {
    test('is off by default and records nothing while off', () {
      final log = DiagnosticsLog();
      log.add(LogLevel.error, 'boom');
      expect(log.enabled, isFalse);
      expect(log.entries, isEmpty);
    });

    test('redacts at write time', () {
      final log = DiagnosticsLog()..enabled = true;
      log.add(LogLevel.error, 'Authorization: Bearer abcdefghijkl');
      expect(log.entries.single.message, isNot(contains('abcdefghijkl')));
    });

    test('ring buffer keeps the newest entries up to the cap', () {
      final log = DiagnosticsLog(capacity: 3)..enabled = true;
      for (var i = 0; i < 5; i++) {
        log.add(LogLevel.info, 'line $i');
      }
      expect(log.entries.map((e) => e.message), ['line 2', 'line 3', 'line 4']);
    });

    test('circular buffer: lazy view, length, entryAt and version', () {
      final log = DiagnosticsLog(capacity: 3)..enabled = true;
      final v0 = log.version;
      for (var i = 0; i < 7; i++) {
        log.add(LogLevel.info, 'line $i');
      }
      expect(log.version, greaterThan(v0));
      expect(log.length, 3);
      expect(log.entryAt(0).message, 'line 4');
      expect(log.entryAt(2).message, 'line 6');
      expect(log.view.map((e) => e.message), ['line 4', 'line 5', 'line 6']);
      expect(log.view.length, 3);
      expect(() => log.entryAt(3), throwsRangeError);
      // `entries` is an explicit copy: later lines do not change it.
      final copy = log.entries;
      log.add(LogLevel.info, 'line 7');
      expect(copy.map((e) => e.message), ['line 4', 'line 5', 'line 6']);
      expect(log.entryAt(0).message, 'line 5');
    });

    test('add bumps the version once; clearing an empty log does not', () {
      final log = DiagnosticsLog(capacity: 1000)..enabled = true;
      final before = log.version;
      log.add(LogLevel.info, 'a');
      expect(log.version, before + 1);
      log.clear();
      expect(log.version, before + 2);
      log.clear();
      expect(log.version, before + 2);
      expect(log.length, 0);
    });

    test('an entry is capped at about 1 KB with a marker', () {
      final log = DiagnosticsLog()..enabled = true;
      log.add(LogLevel.info, 'x ' * 4000);
      final m = log.entryAt(0).message;
      expect(m.length, lessThanOrEqualTo(DiagnosticsLog.maxMessageLength));
      expect(m, endsWith(DiagnosticsLog.truncationMarker));
      log.add(LogLevel.info, 'short');
      expect(log.entryAt(1).message, 'short');
    });

    test('level selector drops lower levels', () {
      final log = DiagnosticsLog()
        ..enabled = true
        ..level = LogLevel.warning;
      log.add(LogLevel.info, 'quiet');
      log.add(LogLevel.error, 'loud');
      expect(log.entries.map((e) => e.message), ['loud']);
    });

    test('clear empties; turning off also clears', () {
      final log = DiagnosticsLog()..enabled = true;
      log.add(LogLevel.error, 'x');
      log.clear();
      expect(log.entries, isEmpty);
      log.add(LogLevel.error, 'y');
      log.enabled = false;
      expect(log.entries, isEmpty);
    });

    test('notifies listeners on change', () {
      final log = DiagnosticsLog()..enabled = true;
      var n = 0;
      log.addListener(() => n++);
      log.add(LogLevel.error, 'x');
      log.clear();
      expect(n, 2);
    });

    test(
      'AppLogger feeds it; the log level is independent of the sink level',
      () {
        final log = DiagnosticsLog()
          ..enabled = true
          ..level = LogLevel.debug;
        final sunk = <String>[];
        final logger = AppLogger(sink: (l, m) => sunk.add(m), diagnostics: log);
        logger.debug('detail');
        logger.error('failed', error: 'password=hunter2-canary');
        expect(sunk, hasLength(1));
        expect(log.entries, hasLength(2));
        expect(
          log.entries.map((e) => e.message).join(),
          isNot(contains('hunter2')),
        );
      },
    );
  });

  group('DiagnosticsBundle', () {
    test('canary scrub: nothing leaks into the preview text', () {
      final log = DiagnosticsLog()..enabled = true;
      for (final l in _dirtyLines()) {
        log.add(LogLevel.error, l);
      }
      final bundle = DiagnosticsBundle.build(
        info: _info,
        errorCategories: const ['timeout', 'auth_failed'],
        entries: log.entries,
        scrubber: const DiagnosticsScrubber(
          knownValues: ['alice-the-admin', 'Fake Show Title S01E01'],
        ),
      );
      for (final c in _canaries) {
        expect(bundle.text, isNot(contains(c)), reason: c);
      }
    });

    test('scrubs again at build time even for lines that bypassed the log', () {
      final bundle = DiagnosticsBundle.build(
        info: _info,
        errorCategories: const [],
        entries: [
          LogEntry(
            time: DateTime.utc(2026),
            level: LogLevel.error,
            message: 'raw 192.0.2.77 hunter2-canary',
          ),
        ],
        scrubber: const DiagnosticsScrubber(knownValues: ['hunter2-canary']),
      );
      expect(bundle.text, isNot(contains('192.0.2.77')));
      expect(bundle.text, isNot(contains('hunter2-canary')));
    });

    test('contains exactly the documented sections, all in the text', () {
      final bundle = DiagnosticsBundle.build(
        info: _info,
        errorCategories: const ['timeout'],
        entries: const [],
      );
      expect(bundle.sections.map((s) => s.id), [
        'app',
        'platform',
        'locale',
        'services',
        'error_categories',
        'log',
      ]);
      for (final s in bundle.sections) {
        expect(bundle.text, contains(s.body));
      }
      expect(bundle.text, contains('0.1.0+1'));
      expect(bundle.text, contains('Android API 34'));
      expect(bundle.text, contains('timeout'));
    });

    test('shared bytes equal the previewed text (utf-8)', () {
      final bundle = DiagnosticsBundle.build(
        info: _info,
        errorCategories: const ['timeout'],
        entries: const [],
      );
      expect(utf8Decode(bundle.bytes), bundle.text);
    });
  });

  group('summary', () {
    test('summaryText has every section but the log', () {
      final bundle = DiagnosticsBundle.build(
        info: const DiagnosticsInfo(
          appVersion: '1.0.0+1',
          buildMode: 'release',
          platform: 'Android API 34',
          locale: 'en',
        ),
        errorCategories: const ['timeout'],
        entries: [
          LogEntry(
            time: DateTime.utc(2026),
            level: LogLevel.info,
            message: 'secret log line',
          ),
        ],
      );
      expect(bundle.logIsEmpty, isFalse);
      expect(bundle.summaryText, contains('Android API 34'));
      expect(bundle.summaryText, contains('timeout'));
      expect(bundle.summaryText, isNot(contains('secret log line')));
      expect(bundle.summaryText, isNot(contains('## Log')));
      expect(bundle.text, contains('secret log line'));
    });
  });

  group('GithubIssueLink', () {
    final repo = Uri.parse('https://github.com/example-owner/example-repo');

    test('https only, issues/new, title and body in the query', () {
      final uri = GithubIssueLink.build(
        repository: repo,
        title: 'Diagnostics',
        body: 'hello',
      );
      expect(uri.scheme, 'https');
      expect(uri.host, 'github.com');
      expect(uri.path, '/example-owner/example-repo/issues/new');
      expect(uri.queryParameters['title'], 'Diagnostics');
      expect(uri.queryParameters['body'], 'hello');
    });

    test('long bodies are truncated to the length bound with a note', () {
      final uri = GithubIssueLink.build(
        repository: repo,
        title: 'T',
        body: List.filled(5000, 'line with spaces & symbols é').join('\n'),
        truncationNote: 'ATTACH THE FILE',
      );
      expect(
        uri.toString().length,
        lessThanOrEqualTo(GithubIssueLink.maxUrlLength),
      );
      expect(uri.queryParameters['body'], contains('ATTACH THE FILE'));
    });

    test('only exactly https://github.com is accepted', () {
      for (final bad in [
        'https://github.com.evil.example/a/b',
        'https://evil-github.com/a/b',
        'https://GITHUB.com.example/a/b',
        'https://example.com/a/b',
        'https://user@github.example/a/b',
        'ftp://github.com/a/b',
      ]) {
        expect(
          () => GithubIssueLink.build(
            repository: Uri.parse(bad),
            title: 't',
            body: 'b',
          ),
          throwsArgumentError,
          reason: bad,
        );
      }
      final ok = GithubIssueLink.build(
        repository: Uri.parse('https://github.com/a/b'),
        title: 't',
        body: 'b',
      );
      expect(ok.scheme, 'https');
      expect(ok.host, 'github.com');
    });

    test('refuses a non-https repository', () {
      expect(
        () => GithubIssueLink.build(
          repository: Uri.parse('http://github.com/a/b'),
          title: 't',
          body: 'b',
        ),
        throwsArgumentError,
      );
    });
  });

  group('DiagnosticsBundle size cap', () {
    List<LogEntry> entries(int n) => [
      for (var i = 0; i < n; i++)
        LogEntry(
          time: DateTime.utc(2026, 1, 1, 0, 0, i % 60),
          level: LogLevel.info,
          message: 'entry number $i سجل ${'x' * 200}',
        ),
    ];

    test('the text never exceeds maxBytes and keeps the newest entries', () {
      for (final max in [2000, 5000, 20000]) {
        final b = DiagnosticsBundle.build(
          info: _info,
          errorCategories: const [],
          entries: entries(400),
          maxBytes: max,
        );
        expect(
          utf8.encode(b.text).length,
          lessThanOrEqualTo(max),
          reason: '$max',
        );
        expect(b.text, contains('entry number 399 '));
        expect(b.text, isNot(contains('entry number 0 ')));
        expect(b.text, contains('older entries left out'));
        // Preview and shared text agree: every section body is in the text.
        for (final s in b.sections) {
          expect(b.text, contains(s.body));
        }
        expect(b.bytes, utf8.encode(b.text));
      }
    });

    test('even with zero log lines the text respects the cap and matches '
        'the sections', () {
      for (final max in [400, 800, 1500]) {
        final b = DiagnosticsBundle.build(
          info: _info,
          errorCategories: [for (var i = 0; i < 80; i++) 'category_$i'],
          entries: entries(30),
          maxBytes: max,
        );
        expect(
          utf8.encode(b.text).length,
          lessThanOrEqualTo(max),
          reason: '$max',
        );
        // Preview and share agree: the text is built from the sections.
        for (final s in b.sections) {
          expect(b.text, contains(s.body), reason: '$max ${s.id}');
        }
        expect(b.bytes, utf8.encode(b.text));
        expect(b.text, contains('## Log'));
      }
    });

    test('a cap smaller than the headings still never exceeds itself', () {
      for (final max in [0, 1, 20, 60]) {
        final b = DiagnosticsBundle.build(
          info: _info,
          errorCategories: const [],
          entries: entries(3),
          maxBytes: max,
        );
        expect(utf8.encode(b.text).length, lessThanOrEqualTo(max));
        expect(b.bytes, utf8.encode(b.text));
      }
    });

    test('the kept entries never shrink as the cap grows (the length is not '
        'monotonic in the number kept)', () {
      // Short first lines and a note whose digit count changes (9 -> 10
      // omitted) make "more entries kept" sometimes shorter than "fewer".
      final mixed = [
        for (var i = 0; i < 14; i++)
          LogEntry(
            time: DateTime.utc(2026, 1, 1, 0, 0, i),
            level: LogLevel.info,
            message: i.isEven ? 'e$i' : 'entry $i ${'y' * (40 + i * 7)}',
          ),
      ];
      final full = utf8
          .encode(
            DiagnosticsBundle.build(
              info: _info,
              errorCategories: const [],
              entries: mixed,
            ).text,
          )
          .length;
      var lastKept = -1;
      for (var max = 330; max <= full; max++) {
        final b = DiagnosticsBundle.build(
          info: _info,
          errorCategories: const [],
          entries: mixed,
          maxBytes: max,
        );
        expect(utf8.encode(b.text).length, lessThanOrEqualTo(max));
        final kept = RegExp(
          r'^\d{4}-',
          multiLine: true,
        ).allMatches(b.text).length;
        expect(kept, greaterThanOrEqualTo(lastKept), reason: 'cap $max');
        lastKept = kept;
      }
      expect(lastKept, mixed.length);
    });

    test('nothing is dropped when it fits, and the boundary is exact', () {
      final all = DiagnosticsBundle.build(
        info: _info,
        errorCategories: const [],
        entries: entries(5),
      );
      final size = utf8.encode(all.text).length;
      for (final (max, dropped) in [(size, false), (size - 1, true)]) {
        final b = DiagnosticsBundle.build(
          info: _info,
          errorCategories: const [],
          entries: entries(5),
          maxBytes: max,
        );
        expect(b.text.contains('older entries left out'), dropped);
        expect(utf8.encode(b.text).length, lessThanOrEqualTo(max));
      }
    });
  });

  group('DiagnosticsBundle services', () {
    test('services, flavor and consent lines carry closed values only', () {
      final b = DiagnosticsBundle.build(
        info: const DiagnosticsInfo(
          appVersion: '0.1.0+1',
          buildMode: 'release',
          platform: 'Android API 34',
          locale: 'en',
          flavor: AppFlavor.play,
          crashReportsConsent: true,
        ),
        errorCategories: const [],
        entries: const [],
        services: const [
          DiagnosticsServiceEntry(
            kind: ServiceKindParam.sonarr,
            servers: 2,
            health: ServiceHealthBucket.partial,
            majorVersion: 4,
            cleartextOptIn: true,
          ),
          DiagnosticsServiceEntry(
            kind: ServiceKindParam.deluge,
            servers: 1,
            health: ServiceHealthBucket.notChecked,
          ),
        ],
      );
      expect(b.text, contains('flavor: play'));
      expect(b.text, contains('crash reports: on'));
      expect(b.text, contains('usage analytics: off'));
      expect(
        b.text,
        contains(
          'sonarr: servers=2, health=partly checked, major=4, cleartext=yes',
        ),
      );
      expect(
        b.text,
        contains(
          'deluge: servers=1, health=not checked, major=unknown, cleartext=no',
        ),
      );
      expect(b.sections.map((s) => s.id), contains('services'));
    });

    test('a major version below 1 reads as unknown, 7 and up as 7+', () {
      String line(int? major) => DiagnosticsServiceEntry(
        kind: ServiceKindParam.sonarr,
        servers: 1,
        health: ServiceHealthBucket.notChecked,
        majorVersion: major,
      ).line;
      expect(line(0), contains('major=unknown'));
      expect(line(-3), contains('major=unknown'));
      expect(line(1), contains('major=1,'));
      expect(line(6), contains('major=6,'));
      expect(line(7), contains('major=7+'));
      expect(line(2026), contains('major=7+'));
    });

    test('no services reads as none configured', () {
      final b = DiagnosticsBundle.build(
        info: _info,
        errorCategories: const [],
        entries: const [],
      );
      expect(b.text, contains('## Services\n(none configured)'));
    });
  });

  group('DiagnosticsBundle profiles line (SRV-16)', () {
    String appSection(int profiles) {
      final b = DiagnosticsBundle.build(
        info: DiagnosticsInfo(
          appVersion: '0.2.0+1',
          buildMode: 'release',
          platform: 'Android API 34',
          locale: 'en',
          profileCount: profiles,
        ),
        errorCategories: const [],
        entries: const [],
      );
      return b.sections.firstWhere((s) => s.id == 'app').body;
    }

    test('the count is a closed bucket, exact for 1, 2, 5 and 6 or more', () {
      expect(appSection(1), contains('profiles: 1\n'));
      expect(appSection(2), contains('profiles: 2\n'));
      expect(appSection(3), contains('profiles: 3-5\n'));
      expect(appSection(5), contains('profiles: 3-5\n'));
      expect(appSection(6), contains('profiles: 6+\n'));
      expect(appSection(40), contains('profiles: 6+\n'));
      // An exact figure never appears.
      expect(appSection(40), isNot(contains('40')));
      expect(appSection(5), isNot(contains('profiles: 5')));
    });

    test('a profile name is scrubbed from the log and every section, even '
        'one that looks like an address or mixes scripts', () {
      final dotted =
          ['canary-profile', 'example', 'invalid'].join('.') + ':8080';
      final host = dotted.split(':').first;
      final mixed = '\u0645\u0646\u0632\u0644 ${['Canary', 'Mixed'].join()} 12';
      final log = DiagnosticsLog()..enabled = true;
      log
        ..add(LogLevel.info, 'switching to $dotted now')
        ..add(LogLevel.info, 'renamed to $mixed')
        ..add(LogLevel.info, 'again $mixed and $host');
      final bundle = DiagnosticsBundle.build(
        info: _info,
        errorCategories: const [],
        entries: log.entries,
        scrubber: DiagnosticsScrubber(knownValues: [dotted, mixed, host]),
      );
      for (final c in [dotted, mixed, host]) {
        expect(bundle.text, isNot(contains(c)), reason: c);
        expect(bundle.summaryText, isNot(contains(c)), reason: c);
        expect(utf8Decode(bundle.bytes), isNot(contains(c)), reason: c);
      }
    });
  });
}

String utf8Decode(List<int> bytes) => const Utf8Decoder().convert(bytes);
