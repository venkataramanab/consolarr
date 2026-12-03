// SPDX-License-Identifier: GPL-3.0-or-later

// Profile names are user text. Whatever the user does in the profile manager
// (add, rename, reorder, choose for startup, switch, delete), no name, id,
// host or key reaches a log line, a breadcrumb, an analytics event or the
// diagnostics bundle. The canaries are built at run time.

import 'dart:convert';

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/settings/application/diagnostics_providers.dart';
import 'package:consolarr/features/settings/presentation/profiles_screen.dart';
import 'package:consolarr/src/first_frame.dart';
import 'package:consolarr/src/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';
import 'package:test_harness/test_harness.dart';

import 'profiles_support.dart';
import 'support.dart';

const _v = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

Future<void> _pumpAll(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('no profile name, id, host or key in any log line, breadcrumb, '
      'event or diagnostics bundle', (tester) async {
    // A name that looks like an address (dots and a port) and one that mixes
    // right-to-left and Latin text: the shapes a scrubber could mishandle.
    final first = ['canary-name', 'example', 'invalid'].join('.') + ':8080';
    final second = '$arabicName ${['Canary', 'Mixed'].join()} 12';
    final host = ['canary', 'box'].join('-');
    final key = List.filled(8, 'q').join();

    final env = ProfilesEnv();
    final settings = SettingsHarness();
    final crumbs = Breadcrumbs()..recordingAllowed = () => true;
    applyVariantView(tester, _v);
    env.disposeAfter(tester);
    await tester.pumpWidget(
      ProfilesEnv.withScope(_v, const Scaffold(body: ProfilesScreen()), [
        ...settings.overrides,
        ...env.overrides,
        breadcrumbsProvider.overrideWithValue(crumbs),
      ]),
    );
    final c = env.containerOf(tester);
    c.read(firstFrameDoneProvider.notifier).markDone();
    await _pumpAll(tester);
    final l10n = AppLocalizations.of(
      tester.element(find.byType(ProfilesScreen)),
    );

    Future<void> enterName(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pumpAndSettle();
    }

    // Add, then rename.
    await tester.tap(find.text(l10n.profilesAdd));
    await _pumpAll(tester);
    await enterName(first);
    await tester.tap(find.text(l10n.profilesNameCreate));
    await _pumpAll(tester);
    await tester.tap(find.byTooltip(l10n.profilesRename(first)));
    await _pumpAll(tester);
    await enterName(second);
    await tester.tap(find.text(l10n.profilesNameSave));
    await _pumpAll(tester);

    // A server under it, so the delete has servers to take along.
    final profiles = await env.storedProfiles();
    final secondId = profiles.singleWhere((p) => p.name == second).id;
    await c.read(connectionProfileRepositoryProvider).setActive(secondId);
    await _pumpAll(tester);
    // The key canary is really stored (as the server's API key), so a
    // mishandled secret path would put it where this test looks.
    final server = await addServerTo(
      c,
      host,
      name: 'Server $host',
      apiKey: key,
    );
    await c
        .read(connectionProfileRepositoryProvider)
        .setActive(defaultProfileId);
    await _pumpAll(tester);

    // Reorder, startup choice, switch.
    await tester.tap(find.byTooltip(l10n.profilesMoveUp(second)));
    await _pumpAll(tester);
    await tester.tap(find.text(l10n.profilesStartupTitle));
    await _pumpAll(tester);
    await tester.tap(find.text(shown(second)).last);
    await _pumpAll(tester);
    await tester.tap(find.byKey(ValueKey('profile-switch-$secondId')));
    await _pumpAll(tester);

    // Delete the active profile with its servers.
    await tester.tap(find.byTooltip(l10n.profilesDelete(second)));
    await _pumpAll(tester);
    await tester.tap(find.text(l10n.profilesDeleteDropOption));
    await _pumpAll(tester);
    await tester.tap(find.text(l10n.profilesDeleteConfirm));
    await _pumpAll(tester);
    expect(await env.storedProfiles(), hasLength(1));

    // What was recorded.
    final lines = [
      for (var i = 0; i < env.log.length; i++) env.log.entryAt(i).message,
    ];
    expect(
      lines.where((l) => l.startsWith('profile_switch')),
      isNotEmpty,
      reason: 'the switches were logged (so this test can see a leak)',
    );
    final events = [
      for (var i = 0; i < env.analytics.events.length; i++)
        '${env.analytics.events[i]} ${env.analytics.parameters[i]}',
    ];
    expect(events, isNotEmpty);
    final trail = [for (final b in crumbs.entries) b.line];
    expect(trail, isNotEmpty);
    // Kept alive while it builds (it is an auto-dispose provider).
    final keep = c.listen(diagnosticsBundleProvider, (_, _) {});
    addTearDown(keep.close);
    final bundle = await settle(
      tester,
      c.read(diagnosticsBundleProvider.future),
    );
    expect(bundle.text, isNotEmpty);

    // The same key as the secret store holds it.
    expect(
      await c.read(serverRepositoryProvider).loadCredentials(server.profile),
      isNotNull,
    );
    final canaries = [
      first,
      first.split(':').first,
      second,
      host,
      key,
      secondId,
      server.profile.id,
      'Server $host',
    ];
    final sinks = {
      'log': lines.join('\n'),
      'breadcrumbs': trail.join('\n'),
      'events': events.join('\n'),
      'bundle': bundle.text,
      'share text': utf8.decode(bundle.bytes),
      'issue summary': bundle.summaryText,
    };
    for (final sink in sinks.entries) {
      for (final canary in canaries) {
        expect(
          sink.value,
          isNot(contains(canary)),
          reason: '${sink.key} must not hold a name, id, host or key',
        );
      }
    }
    for (final line in lines) {
      for (final ch in ['/', '.', ':']) {
        expect(line, isNot(contains(ch)), reason: 'strict log format: $line');
      }
      expect(const DiagnosticsScrubber().scrub(line), line);
    }
  });
}
