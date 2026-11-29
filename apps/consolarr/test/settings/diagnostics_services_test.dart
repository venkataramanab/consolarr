// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/settings/application/diagnostics_providers.dart';
import 'package:consolarr/features/settings/application/services_check.dart';
import 'package:consolarr/features/settings/application/settings_providers.dart';
import 'package:consolarr/features/settings/domain/app_settings.dart';
import 'package:consolarr/features/settings/presentation/diagnostics_preview_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/rendering.dart' show SemanticsNode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';
import 'package:test_harness/test_harness.dart';

import 'screens_support.dart';

Future<AppLocalizations> _en() =>
    AppLocalizations.delegate.load(const Locale('en'));

/// The WCAG contrast ratio between two opaque colours.
double wcagContrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

/// The labels of every live-region node on screen. A live region is announced
/// whenever its label changes (it does not go through
/// `SystemChannels.accessibility`), so the label is what to assert on.
List<String> liveRegionLabels(WidgetTester tester) {
  final out = <String>[];
  void visit(SemanticsNode n) {
    final d = n.getSemanticsData();
    if (d.flagsCollection.isLiveRegion) out.add(d.label);
    n.visitChildren((c) {
      visit(c);
      return true;
    });
  }

  visit(
    tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!,
  );
  return out;
}

void expectLiveLabelUnchanged(WidgetTester tester, String expected) {
  expect(liveRegionLabels(tester), [expected]);
}

ServerEntry _withPrefix(String id, String prefix) => ServerEntry(
  profile: ServerProfile.parse(
    id: id,
    name: 'Example $id',
    kind: ServiceKind.sonarr,
    address: 'https://sonarr.example',
    pathPrefix: prefix,
    headerNames: const ['X-Edge-Token'],
  ).valueOrNull!,
  sortOrder: 0,
);

Future<ProviderContainer> _pump(
  WidgetTester tester,
  ScreenHarness h, {
  HarnessVariant v = wide,
}) async {
  applyVariantView(tester, v);
  await tester.pumpWidget(h.screen(v, const DiagnosticsPreviewScreen()));
  final c = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
  await tester.pumpAndSettle();
  return c;
}

Future<DiagnosticsBundle> _bundle(ProviderContainer c) {
  final sub = c.listen(diagnosticsBundleProvider, (_, _) {});
  addTearDown(sub.close);
  return c.read(diagnosticsBundleProvider.future);
}

void main() {
  group('serviceEntries (pure)', () {
    final a = entry('a');
    final b = entry('b');
    final q = entry('q', kind: ServiceKind.qbittorrent, allowCleartext: true);

    test('not checked: one line per kind with a server, no names or ids', () {
      final e = serviceEntries([a, b, q], const ServicesCheckState());
      expect(e.map((x) => x.line), [
        'sonarr: servers=2, health=not checked, major=unknown, cleartext=no',
        'qbittorrent: servers=1, health=not checked, major=unknown, '
            'cleartext=yes',
      ]);
    });

    test('worst checked health wins; a mix with unchecked is partial', () {
      const done = ServicesCheckState(
        phase: ServicesCheckPhase.done,
        results: {
          'a': ServerCheckResult(ServerHealth.healthy, majorVersion: 4),
          'b': ServerCheckResult(ServerHealth.unauthorized, majorVersion: 3),
        },
      );
      final e = serviceEntries([a, b], done).single;
      expect(e.health, ServiceHealthBucket.unauthorized);
      expect(e.majorVersion, 4);
      final partial = serviceEntries(
        [a, b],
        const ServicesCheckState(
          results: {'a': ServerCheckResult(ServerHealth.healthy)},
        ),
      );
      expect(partial.single.health, ServiceHealthBucket.partial);
    });

    test('a major version from the last successful check is used', () {
      final e = serviceEntries(
        [a, q],
        const ServicesCheckState(),
        lastMajors: const {'a': 5, 'q': 5},
      );
      expect(e.map((x) => x.line), [
        'sonarr: servers=1, health=not checked, major=5, cleartext=no',
        'qbittorrent: servers=1, health=not checked, major=5, cleartext=yes',
      ]);
    });

    test('a fresh check result wins over the remembered major', () {
      final e = serviceEntries(
        [a],
        const ServicesCheckState(
          phase: ServicesCheckPhase.done,
          results: {
            'a': ServerCheckResult(ServerHealth.healthy, majorVersion: 4),
          },
        ),
        lastMajors: const {'a': 3},
      );
      expect(e.single.majorVersion, 4);
    });

    test(
      'the major is a capped closed set: 7 or later, never a raw number',
      () {
        final e = serviceEntries(
          [a],
          const ServicesCheckState(),
          lastMajors: const {'a': 2026},
        );
        expect(e.single.majorVersion, 7);
        expect(e.single.line, contains('major=7+'));
        expect(
          serviceEntries(
            [a],
            const ServicesCheckState(),
            lastMajors: const {'a': 0},
          ).single.majorVersion,
          isNull,
        );
      },
    );

    test('while checking, unresolved servers read as checking', () {
      final e = serviceEntries([
        a,
      ], const ServicesCheckState(phase: ServicesCheckPhase.checking));
      expect(e.single.health, ServiceHealthBucket.checking);
    });

    test('health that is already known counts as checked', () {
      final e = serviceEntries(
        [a],
        const ServicesCheckState(),
        known: const {'a': ServerHealth.degraded},
      );
      expect(e.single.health, ServiceHealthBucket.degraded);
    });
  });

  group('bundle', () {
    test('custom header values and the path prefix are scrubbed', () async {
      final server = _withPrefix('a', '/canaryprefix');
      final h = ScreenHarness(
        stored: {SettingsKeys.diagnosticsEnabled: '1'},
        servers: [server],
      );
      h.ui.repo.credentials['a'] = const ServerCredentials(
        headers: [HeaderEntry(name: 'X-Edge-Token', value: 'canary-edge-val')],
      );
      final c = ProviderContainer(overrides: h.overrides);
      addTearDown(c.dispose);
      c.read(diagnosticsLogProvider)
        ..add(LogLevel.error, 'proxy said canary-edge-val is wrong')
        ..add(LogLevel.error, 'GET /canaryprefix failed');
      final bundle = await _bundle(c);
      for (final text in [
        bundle.text,
        bundle.summaryText,
        String.fromCharCodes(bundle.bytes),
      ]) {
        expect(text, isNot(contains('canary-edge-val')));
        expect(text, isNot(contains('canaryprefix')));
      }
      expect(bundle.text, contains('X-Edge-Token'.isEmpty ? '' : 'sonarr:'));
    });

    test('building it starts no network call and no health provider', () async {
      final h = ScreenHarness(
        servers: [entry('a'), entry('b')],
        recordingSinks: false,
      );
      final c = ProviderContainer(overrides: h.overrides);
      addTearDown(c.dispose);
      final bundle = await _bundle(c);
      expect(h.ui.tester.profiles, isEmpty);
      expect(bundle.text, contains('health=not checked'));
      expect(bundle.text, contains('flavor: foss'));
      expect(bundle.text, contains('crash reports: off'));
      expect(bundle.text, contains('usage analytics: off'));
    });

    test('the major of a successful check reaches the bundle, with no new '
        'probe, for a qBittorrent v5 server too', () async {
      final h = ScreenHarness(
        servers: [
          entry('r', kind: ServiceKind.radarr, address: 'https://r.example'),
          entry(
            'q',
            kind: ServiceKind.qbittorrent,
            address: 'https://q.example',
          ),
        ],
      );
      h.ui.tester.outcomes
        ..clear()
        ..add(const ConnectionTestSuccess(version: 'v5.1.4', majorVersion: 5));
      final c = ProviderContainer(overrides: h.overrides);
      addTearDown(c.dispose);
      for (final id in ['r', 'q']) {
        final sub = c.listen(serverHealthProvider(id), (_, _) {});
        addTearDown(sub.close);
        await c.read(serverHealthProvider(id).future);
      }
      final probes = h.ui.tester.profiles.length;
      final bundle = await _bundle(c);
      expect(h.ui.tester.profiles.length, probes);
      expect(
        bundle.text,
        contains('radarr: servers=1, health=healthy, major=5'),
      );
      expect(
        bundle.text,
        contains('qbittorrent: servers=1, health=healthy, major=5'),
      );
      expect(bundle.text, isNot(contains('major=unknown')));
    });

    test('a failed check keeps the major of the last successful one', () async {
      final h = ScreenHarness(servers: [entry('a')]);
      h.ui.tester.outcomes
        ..clear()
        ..addAll([
          const ConnectionTestSuccess(version: '4.0.1', majorVersion: 4),
          const ConnectionTestFailure(AppError(ErrorCategory.timeout)),
        ]);
      final c = ProviderContainer(overrides: h.overrides);
      addTearDown(c.dispose);
      final sub = c.listen(serverHealthProvider('a'), (_, _) {});
      addTearDown(sub.close);
      await c.read(serverHealthProvider('a').future);
      c.invalidate(serverHealthProvider('a'));
      await c.read(serverHealthProvider('a').future);
      final bundle = await _bundle(c);
      expect(bundle.text, contains('health=degraded, major=4'));
    });

    test(
      'an already resolved server health is used without a new probe',
      () async {
        final h = ScreenHarness(servers: [entry('a')]);
        final c = ProviderContainer(overrides: h.overrides);
        addTearDown(c.dispose);
        final sub = c.listen(serverHealthProvider('a'), (_, _) {});
        addTearDown(sub.close);
        await c.read(serverHealthProvider('a').future);
        final probes = h.ui.tester.profiles.length;
        final bundle = await _bundle(c);
        expect(h.ui.tester.profiles.length, probes);
        expect(bundle.text, contains('health=healthy'));
      },
    );
  });

  group('a check result updates only the Services section', () {
    test(
      'no credentials or platform are reloaded, the rest is identical',
      () async {
        final h = ScreenHarness(
          stored: {SettingsKeys.diagnosticsEnabled: '1'},
          servers: [entry('a'), entry('b')],
        );
        final c = ProviderContainer(overrides: h.overrides);
        addTearDown(c.dispose);
        c.read(diagnosticsLogProvider).add(LogLevel.error, 'something failed');
        await _bundle(c);
        // Let the settings load and any rebuild it causes finish first.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final first = await c.read(diagnosticsBundleProvider.future);
        final credentialsAfterBuild = h.ui.repo.loadCredentialsCalls;
        final platformAfterBuild = h.base.actions.platformCalls;
        expect(credentialsAfterBuild, greaterThanOrEqualTo(2));
        expect(platformAfterBuild, greaterThanOrEqualTo(1));
        final seen = <DiagnosticsBundle>[];
        final sub = c.listen(diagnosticsBundleProvider, (_, next) {
          final v = next.value;
          if (v != null) seen.add(v);
        });
        addTearDown(sub.close);

        await c.read(servicesCheckProvider.notifier).check();
        await Future<void>.delayed(Duration.zero);

        // The check read the credentials once per server (its own probe); the
        // bundle read none and asked for no platform description.
        expect(h.ui.repo.loadCredentialsCalls, credentialsAfterBuild + 2);
        expect(h.base.actions.platformCalls, platformAfterBuild);
        expect(seen, isNotEmpty);
        final last = c.read(diagnosticsBundleProvider).requireValue;
        expect(last.text, contains('health=healthy'));
        expect(first.text, contains('health=not checked'));
        String section(DiagnosticsBundle b, String id) =>
            b.sections.firstWhere((s) => s.id == id).body;
        for (final id in ['app', 'platform', 'locale', 'error_categories']) {
          expect(section(last, id), section(first, id), reason: id);
        }
        expect(section(last, 'log'), section(first, 'log'));
        expect(section(last, 'services'), isNot(section(first, 'services')));
        expect(last.bytes, utf8.encode(last.text));
      },
    );

    test('withServices keeps the size cap', () {
      final entries = [
        for (var i = 0; i < 300; i++)
          LogEntry(
            time: DateTime.utc(2026),
            level: LogLevel.info,
            message: 'line $i ${'x' * 300}',
          ),
      ];
      final base = DiagnosticsBundle.build(
        info: const DiagnosticsInfo(
          appVersion: '1',
          buildMode: 'debug',
          platform: 'p',
          locale: 'en',
        ),
        errorCategories: const [],
        entries: entries,
        maxBytes: 20000,
      );
      final updated = base.withServices([
        for (final k in ServiceKindParam.values)
          DiagnosticsServiceEntry(
            kind: k,
            servers: 1,
            health: ServiceHealthBucket.healthy,
          ),
      ]);
      expect(updated.bytes.length, lessThanOrEqualTo(20000));
      expect(updated.text, contains('health=healthy'));
      expect(updated.text, contains('line 299 '));
    });
  });

  group('preview states', () {
    testWidgets('not checked: button and words, no probe started', (
      tester,
    ) async {
      final l10n = await _en();
      final h = ScreenHarness(
        stored: {SettingsKeys.diagnosticsEnabled: '1'},
        servers: [entry('a')],
      );
      await _pump(tester, h);
      expect(find.text(l10n.diagServicesCheck), findsOneWidget);
      expect(find.text(l10n.diagServicesNotChecked), findsOneWidget);
      expect(find.textContaining('health=not checked'), findsOneWidget);
      expect(h.ui.tester.profiles, isEmpty);
    });

    testWidgets('checking: the button is disabled and says so; then done '
        'reads out the result in words', (tester) async {
      final l10n = await _en();
      final h = ScreenHarness(
        stored: {SettingsKeys.diagnosticsEnabled: '1'},
        servers: [entry('a'), entry('b')],
      );
      h.ui.tester.gate = Completer<void>();
      await _pump(tester, h);
      await tester.tap(find.text(l10n.diagServicesCheck));
      await tester.pump();
      await tester.pump();
      expect(find.text(l10n.diagServicesChecking), findsWidgets);
      final button = tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.text(l10n.diagServicesChecking).first,
          matching: find.bySubtype<OutlinedButton>(),
        ),
      );
      expect(button.onPressed, isNull);
      expect(find.textContaining('health=checking'), findsOneWidget);

      h.ui.tester.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text(l10n.diagServicesDone(2, 0)), findsOneWidget);
      expect(find.text(l10n.diagServicesCheckAgain), findsOneWidget);
      expect(find.textContaining('health=healthy'), findsOneWidget);
      expect(find.textContaining('major=unknown'), findsOneWidget);
    });

    testWidgets('problems are counted in the words', (tester) async {
      final l10n = await _en();
      final h = ScreenHarness(
        stored: {SettingsKeys.diagnosticsEnabled: '1'},
        servers: [entry('a')],
        healthTester: FakeTester([
          const ConnectionTestFailure(AppError(ErrorCategory.authFailed)),
        ]),
      );
      await _pump(tester, h);
      await tester.tap(find.text(l10n.diagServicesCheck));
      await tester.pumpAndSettle();
      expect(find.text(l10n.diagServicesDone(1, 1)), findsOneWidget);
      expect(find.textContaining('health=unauthorized'), findsOneWidget);
    });

    testWidgets('partial: a server added after the check is not covered', (
      tester,
    ) async {
      final l10n = await _en();
      final stream = StreamController<List<ServerEntry>>();
      addTearDown(stream.close);
      final h = ScreenHarness(
        stored: {SettingsKeys.diagnosticsEnabled: '1'},
        serversStream: () => stream.stream,
      );
      stream.add([entry('a')]);
      await _pump(tester, h);
      await tester.tap(find.text(l10n.diagServicesCheck));
      await tester.pumpAndSettle();
      stream.add([entry('a'), entry('b')]);
      await tester.pumpAndSettle();
      expect(find.text(l10n.diagServicesPartial), findsOneWidget);
    });

    testWidgets('failed: the whole check could not run, retry is offered', (
      tester,
    ) async {
      final l10n = await _en();
      final stream = StreamController<List<ServerEntry>>();
      addTearDown(stream.close);
      final h = ScreenHarness(
        stored: {SettingsKeys.diagnosticsEnabled: '1'},
        serversStream: () => stream.stream,
      );
      stream.add([entry('a')]);
      await _pump(tester, h);
      stream.addError(StateError('db'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.diagServicesCheck));
      await tester.pumpAndSettle();
      expect(find.text(l10n.diagServicesFailed), findsOneWidget);
      expect(find.text(l10n.diagServicesCheckAgain), findsOneWidget);
    });

    testWidgets('I-2: poll ticks leave the live-region label untouched, and '
        'it changes exactly once per phase change', (tester) async {
      final l10n = await _en();
      final handle = tester.ensureSemantics();
      final gate = Completer<void>();
      final h = ScreenHarness(
        stored: {SettingsKeys.diagnosticsEnabled: '1'},
        servers: [entry('a')],
      );
      final c = await _pump(tester, h);
      final seen = <String>[];
      void record() {
        final labels = liveRegionLabels(tester);
        expect(labels, hasLength(1), reason: 'one live region on the screen');
        if (seen.isEmpty || seen.last != labels.single) {
          seen.add(labels.single);
        }
      }

      record();
      expect(seen, [l10n.diagServicesNotChecked]);
      // Ticks before any check: the same label every time.
      for (var i = 0; i < 3; i++) {
        c.invalidate(serversProvider);
        await tester.pump(const Duration(seconds: 10));
        expectLiveLabelUnchanged(tester, seen.last);
      }
      // One phase change: not checked -> done (the fake check is instant).
      await tester.tap(find.text(l10n.diagServicesCheck));
      await tester.pumpAndSettle();
      record();
      expect(seen, [l10n.diagServicesNotChecked, l10n.diagServicesDone(1, 0)]);
      // Health refreshes elsewhere invalidate the server list repeatedly.
      for (var i = 0; i < 3; i++) {
        c.invalidate(serversProvider);
        await tester.pump(const Duration(seconds: 10));
        expectLiveLabelUnchanged(tester, seen.last);
      }
      expect(seen, hasLength(2), reason: 'exactly one change per phase');
      gate.complete();
      handle.dispose();
    });

    testWidgets('I-2 (proof): the check fails when the label ticks', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final tick = ValueNotifier<int>(0);
      addTearDown(tick.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<int>(
            valueListenable: tick,
            builder: (_, n, _) => Semantics(
              liveRegion: true,
              child: Text('checked $n seconds ago'),
            ),
          ),
        ),
      );
      await tester.pump();
      final first = liveRegionLabels(tester).single;
      tick.value++;
      await tester.pump();
      expect(
        () => expectLiveLabelUnchanged(tester, first),
        throwsA(isA<TestFailure>()),
      );
      handle.dispose();
    });
  });

  group('matrix: every state is accessible', () {
    // The whole matrix (3 sizes x 2 scales x 3 locales x 2 themes) for every
    // state of the services check, with the tap-target, label and contrast
    // guidelines.
    //
    // I-4 (resolved): Flutter's contrast guideline used to misread three
    // nodes here (the empty-log line and the GitHub note at scale 1.0, and the
    // "checking" status), mostly in the light theme. None was a contrast bug:
    // it took the commonest light and dark colours of the text's box plus
    // 4 px, so a colour that no token paints (a blend of the page with a
    // border or with anti-aliasing, 1.6:1 against the page) stood in for the
    // text colour, and it matched elements by text alone (the disabled
    // button's greyed label, which repeats the status text, was judged as the
    // status line). The harness `TextContrastGuideline` reads the glyph colour
    // in the text's own box and attributes each element to its own node, so
    // every label is judged at every size, scale, locale and theme, with no
    // exemption.
    Future<void> verifyState(
      WidgetTester tester,
      HarnessVariant v,
      AppLocalizations l10n,
    ) async {
      await expectTapTargets(tester);
      await expectLabeledTapTargets(tester);
      try {
        await expectTextContrastWhileScrolling(tester);
      } on TestFailure catch (e) {
        fail('${v.label}: ${e.message}');
      }
    }

    Future<void> runPhase(
      WidgetTester tester,
      String phase,
      Future<void> Function(
        ScreenHarness h,
        StreamController<List<ServerEntry>>? stream,
        AppLocalizations l10n,
      )
      reach,
    ) async {
      final controllers = <StreamController<List<ServerEntry>>>[];
      addTearDown(() {
        for (final c in controllers) {
          c.close();
        }
      });
      late ScreenHarness h;
      StreamController<List<ServerEntry>>? stream;
      await pumpMatrix(
        tester,
        (v) {
          stream = StreamController<List<ServerEntry>>();
          controllers.add(stream!);
          h = ScreenHarness(
            stored: {SettingsKeys.diagnosticsEnabled: '1'},
            serversStream: () => stream!.stream,
          );
          stream!.add([entry('a')]);
          return h.screen(v, const DiagnosticsPreviewScreen());
        },
        verify: (v) async {
          final l10n = await AppLocalizations.delegate.load(v.locale);
          await reach(h, stream, l10n);
          await verifyState(tester, v, l10n);
        },
      );
    }

    Future<void> tapCheck(WidgetTester tester) async {
      await tester.tap(find.byType(OutlinedButton).first);
    }

    testWidgets('services check, not checked', (tester) async {
      await runPhase(tester, 'not checked', (h, s, l10n) async {});
    });

    testWidgets('services check, checking', (tester) async {
      await runPhase(tester, 'checking', (h, s, l10n) async {
        h.ui.tester.gate = Completer<void>();
        await tapCheck(tester);
        await tester.pump();
        await tester.pump();
        expect(find.byType(BusyIndicator), findsOneWidget);
        // Release the probe at the end so the test leaves nothing running.
        addTearDown(() {
          final gate = h.ui.tester.gate;
          if (gate != null && !gate.isCompleted) gate.complete();
        });
      });
    });

    testWidgets('services check, done', (tester) async {
      await runPhase(tester, 'done', (h, s, l10n) async {
        await tapCheck(tester);
        await tester.pumpAndSettle();
      });
    });

    testWidgets('services check, partial', (tester) async {
      await runPhase(tester, 'partial', (h, s, l10n) async {
        await tapCheck(tester);
        await tester.pumpAndSettle();
        s!.add([entry('a'), entry('b')]);
        await tester.pumpAndSettle();
        expect(find.text(l10n.diagServicesPartial), findsOneWidget);
      });
    });

    testWidgets('services check, failed', (tester) async {
      await runPhase(tester, 'failed', (h, s, l10n) async {
        s!.addError(StateError('db'));
        await tester.pumpAndSettle();
        await tapCheck(tester);
        await tester.pumpAndSettle();
        expect(find.text(l10n.diagServicesFailed), findsOneWidget);
      });
    });
  });
}
