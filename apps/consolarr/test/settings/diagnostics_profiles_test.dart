// SPDX-License-Identifier: GPL-3.0-or-later

// SRV-16 diagnostics: the bundle reports the profile count as a bucket, the
// per-kind counts cover every profile, "Check services" probes only the
// active profile's servers, and profile names are scrubbed like server names.
// The canaries are built at run time.

import 'package:consolarr/features/servers/domain/server_repository.dart';
import 'package:consolarr/features/settings/application/settings_providers.dart';
import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/settings/application/diagnostics_providers.dart';
import 'package:consolarr/features/settings/application/services_check.dart';
import 'package:consolarr/src/first_frame.dart';
import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observability/observability.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test_harness/test_harness.dart';

import 'profiles_support.dart';
import 'support.dart';

/// Records the host of every server probed and answers like a healthy
/// Sonarr.
class _RecordingTester implements ConnectionTester {
  final List<String> hosts = [];

  @override
  Future<ConnectionTestOutcome> test(
    ServerProfile profile,
    ServerCredentials credentials,
  ) async {
    hosts.add(profile.baseUri.host);
    return const ConnectionTestSuccess(version: '4.0.1', majorVersion: 4);
  }
}

const _v = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

Future<ProviderContainer> _container(
  WidgetTester tester,
  ProfilesEnv env,
  SettingsHarness settings,
  _RecordingTester factory,
) async {
  env.disposeAfter(tester);
  await tester.pumpWidget(
    ProfilesEnv.withScope(_v, const SizedBox(), [
      ...settings.overrides,
      ...env.overrides,
      healthTesterProvider.overrideWithValue(factory),
      diagnosticsLogProvider.overrideWithValue(env.log),
    ]),
  );
  final c = env.containerOf(tester);
  c.read(firstFrameDoneProvider.notifier).markDone();
  return c;
}

Future<DiagnosticsBundle> _bundle(WidgetTester tester, ProviderContainer c) {
  final keep = c.listen(diagnosticsBundleProvider, (_, _) {});
  addTearDown(keep.close);
  return settle(tester, c.read(diagnosticsBundleProvider.future));
}

String _appSection(DiagnosticsBundle b) =>
    b.sections.firstWhere((s) => s.id == 'app').body;

void main() {
  testWidgets('Check services contacts only the active profile\'s servers', (
    tester,
  ) async {
    final env = ProfilesEnv();
    final factory = _RecordingTester();
    final c = await _container(tester, env, SettingsHarness(), factory);
    final repo = c.read(connectionProfileRepositoryProvider);
    final servers = c.read(serverRepositoryProvider);

    Future<void> save(String name, String address) async {
      final saved = await servers.save(
        ServerDraft(
          name: name,
          kind: ServiceKind.sonarr,
          address: address,
          allowCleartext: true,
          credentials: ServerCredentials(apiKey: List.filled(8, 'k').join()),
        ),
      );
      expect(saved.isOk, isTrue);
    }

    await save('First', 'http://first.example');
    final other = await addProfileTo(c, 'Other');
    await repo.setActive(other);
    await save('Second', 'http://second.example');
    await repo.setActive(defaultProfileId);

    final sub = c.listen(serversProvider, (_, _) {});
    addTearDown(sub.close);
    final keep = c.listen(servicesCheckProvider, (_, _) {});
    addTearDown(keep.close);
    await settle(tester, c.read(servicesCheckProvider.notifier).check());

    expect(factory.hosts, isNotEmpty, reason: 'the active one was probed');
    expect(factory.hosts.toSet(), {
      'first.example',
    }, reason: 'zero requests to the other profile\'s server');
    expect(c.read(servicesCheckProvider).results, hasLength(1));

    // And the other way round.
    factory.hosts.clear();
    await repo.setActive(other);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    await settle(tester, c.read(servicesCheckProvider.notifier).check());
    expect(factory.hosts.toSet(), {'second.example'});
  });

  testWidgets('the profile count is a bucket and the per-kind counts cover '
      'every profile', (tester) async {
    final env = ProfilesEnv();
    final c = await _container(
      tester,
      env,
      SettingsHarness(),
      _RecordingTester(),
    );
    final servers = c.read(serverRepositoryProvider);
    final repo = c.read(connectionProfileRepositoryProvider);
    final ids = <String>[defaultProfileId];

    Future<void> expectCount(String label) async {
      final b = await _bundle(tester, c);
      expect(_appSection(b), contains('profiles: $label\n'));
    }

    await expectCount('1');
    ids.add(await addProfileTo(c, 'Two'));
    c.invalidate(diagnosticsBundleProvider);
    await expectCount('2');
    for (final n in ['Three', 'Four', 'Five']) {
      ids.add(await addProfileTo(c, n));
    }
    c.invalidate(diagnosticsBundleProvider);
    await expectCount('3-5');
    ids.add(await addProfileTo(c, 'Six'));
    c.invalidate(diagnosticsBundleProvider);
    await expectCount('6+');
    expect(ids, hasLength(6));

    // One Sonarr server in each of two profiles reads as a bucket of two,
    // although only one profile is active (every profile counts).
    Future<void> save(String name) async => servers.save(
      ServerDraft(
        name: name,
        kind: ServiceKind.sonarr,
        address: 'https://$name.example',
        credentials: ServerCredentials(apiKey: List.filled(8, 'k').join()),
      ),
    );
    await save('first');
    await repo.setActive(ids[1]);
    await save('second');
    c.invalidate(diagnosticsBundleProvider);
    final b = await _bundle(tester, c);
    final services = b.sections.firstWhere((s) => s.id == 'services').body;
    expect(services, contains('sonarr: servers=2,'));
  });

  testWidgets('profile names are scrubbed from the bundle like server names', (
    tester,
  ) async {
    final dotted = ['canary-profile', 'example', 'invalid'].join('.') + ':8080';
    final mixed = '$arabicName ${['Canary', 'Mixed'].join()} 12';
    final env = ProfilesEnv();
    final c = await _container(
      tester,
      env,
      SettingsHarness(),
      _RecordingTester(),
    );
    await addProfileTo(c, dotted);
    await addProfileTo(c, mixed);
    env.log
      ..add(LogLevel.info, 'opened $dotted today')
      ..add(LogLevel.info, 'opened $mixed today');
    final b = await _bundle(tester, c);
    for (final canary in [dotted, dotted.split(':').first, mixed]) {
      expect(b.text, isNot(contains(canary)));
      expect(b.summaryText, isNot(contains(canary)));
    }
    expect(b.text, contains('opened'), reason: 'the lines are there');
  });
}
