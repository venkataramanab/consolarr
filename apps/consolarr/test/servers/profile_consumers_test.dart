// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/features/dashboard/application/dashboard_providers.dart';
import 'package:consolarr/features/dashboard/data/dashboard_cache.dart';
import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/data/drift_connection_profile_repository.dart';
import 'package:consolarr/features/servers/data/drift_server_repository.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/settings/application/diagnostics_providers.dart';
import 'package:consolarr/features/settings/application/settings_providers.dart';
import 'package:consolarr/features/settings/domain/app_settings.dart';
import 'package:consolarr/src/cache/payload_cache.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:consolarr/src/first_frame.dart';
import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observability/observability.dart';
import 'package:security/security.dart';

import '../settings/screens_support.dart';

/// Consumers that need every server, not only the active profile's: the
/// diagnostics scrub list and the dashboard cache.
void main() {
  late AppDatabase db;
  late InMemorySecretStore secrets;
  late DriftPayloadCache cache;
  late DriftServerRepository servers;
  late DriftConnectionProfileRepository profiles;

  // Canaries are built at runtime, never written as literals.
  final canaryHost = ['inactive', 'canary', 'host'].join('-');
  final canaryKey = ['inactive', 'canary', 'key', '12345678'].join('_');
  final canaryUser = ['inactive', 'canary', 'user'].join('-');

  ServerDraft draft(String host, {String? apiKey, String? user}) => ServerDraft(
    name: 'Server $host',
    kind: ServiceKind.sonarr,
    address: 'https://$host.example',
    pathPrefix: '',
    authMode: AuthMode.apiKey,
    allowCleartext: false,
    credentials: ServerCredentials(
      apiKey: apiKey ?? 'active_key_$host',
      username: user,
    ),
  );

  /// An active profile with one server and an inactive one with the canaries.
  Future<({String active, String inactive})> twoProfiles() async {
    final active = (await servers.save(draft('activehost'))).valueOrNull!;
    final work = (await profiles.create('Work')).valueOrNull!;
    await profiles.setActive(work.id);
    final inactive = (await servers.save(
      draft(canaryHost, apiKey: canaryKey, user: canaryUser),
    )).valueOrNull!;
    await profiles.setActive(active.connectionProfileId);
    expect(inactive.connectionProfileId, work.id);
    return (active: active.profile.id, inactive: inactive.profile.id);
  }

  setUp(() {
    db = AppDatabase.memory();
    secrets = InMemorySecretStore();
    cache = DriftPayloadCache(db);
    servers = DriftServerRepository(db: db, secrets: secrets, cache: cache);
    profiles = DriftConnectionProfileRepository(db: db, servers: servers);
  });
  tearDown(() => db.close());

  group('diagnostics bundle', () {
    test('scrubs the known values of an inactive profile too', () async {
      await twoProfiles();
      final h = ScreenHarness(stored: {SettingsKeys.diagnosticsEnabled: '1'});
      final c = ProviderContainer(
        overrides: [
          firstFrameDoneProvider.overrideWith(_DoneFirstFrame.new),
          ...h.base.overrides,
          serverRepositoryProvider.overrideWithValue(servers),
          profilesProvider.overrideWith((ref) => profiles.watchAll()),
        ],
      );
      addTearDown(c.dispose);
      c.listen(settingsProvider, (_, _) {});
      await pumpEventQueue();
      expect(c.read(settingsProvider).loaded, isTrue);
      c.read(diagnosticsLogProvider)
        ..add(LogLevel.error, 'saw $canaryHost.example then marker-one')
        ..add(LogLevel.error, 'saw $canaryKey then marker-two')
        ..add(LogLevel.error, 'saw $canaryUser then marker-three');
      final sub = c.listen(diagnosticsBundleProvider, (_, _) {});
      addTearDown(sub.close);
      final bundle = await c.read(diagnosticsBundleProvider.future);
      // The log lines are in the bundle (the canaries are not scrubbed by
      // accident of an empty log).
      expect(bundle.text, contains('marker-one'));
      expect(bundle.text, contains('marker-three'));
      for (final text in [
        bundle.text,
        bundle.summaryText,
        String.fromCharCodes(bundle.bytes),
      ]) {
        expect(text, isNot(contains(canaryHost)));
        expect(text, isNot(contains(canaryKey)));
        expect(text, isNot(contains(canaryUser)));
      }
    });
  });

  group('dashboard cache', () {
    test('the stored server ids include inactive profiles', () async {
      final ids = await twoProfiles();
      final c = ProviderContainer(
        overrides: [serverRepositoryProvider.overrideWithValue(servers)],
      );
      addTearDown(c.dispose);
      final stored = await c.read(dashboardServerIdsProvider)();
      expect(stored, {ids.active, ids.inactive});
    });

    test('pruning keeps the inactive profile\'s rows, drops a deleted one\'s '
        '(and an inactive server is not "deleted")', () async {
      final ids = await twoProfiles();
      final stamp = DateTime.utc(2026);
      for (final id in [ids.active, ids.inactive, 'gone']) {
        await cache.write(id, 'dashboard.upcoming', '{}', stamp);
      }
      final c = ProviderContainer(
        overrides: [serverRepositoryProvider.overrideWithValue(servers)],
      );
      addTearDown(c.dispose);
      final stored = (await c.read(dashboardServerIdsProvider)())!;
      expect(stored.contains(ids.inactive), isTrue);
      await DashboardCache(cache).prune(stored);
      expect(await cache.read(ids.active, 'dashboard.upcoming'), isNotNull);
      expect(await cache.read(ids.inactive, 'dashboard.upcoming'), isNotNull);
      expect(await cache.read('gone', 'dashboard.upcoming'), isNull);
    });
  });
}

class _DoneFirstFrame extends FirstFrameDone {
  @override
  bool build() => true;
}
