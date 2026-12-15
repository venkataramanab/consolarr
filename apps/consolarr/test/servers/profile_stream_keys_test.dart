// SPDX-License-Identifier: GPL-3.0-or-later

// drift shares one query stream between statements with the same SQL text and
// variables, and it keeps the `readsFrom` of whichever was registered first.
// A profile or connection stream that reads `SELECT 1` like the servers list
// does would then only refresh when a server row changes, never when the
// profile or the active server does.

import 'package:consolarr/features/servers/data/drift_connection_profile_repository.dart';
import 'package:consolarr/features/servers/data/drift_server_repository.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/src/cache/payload_cache.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:security/security.dart';

void main() {
  late AppDatabase db;
  late DriftServerRepository servers;
  late DriftConnectionProfileRepository profiles;

  setUp(() {
    db = AppDatabase.memory();
    servers = DriftServerRepository(
      db: db,
      secrets: InMemorySecretStore(),
      cache: DriftPayloadCache(db),
    );
    profiles = DriftConnectionProfileRepository(db: db, servers: servers);
  });
  tearDown(() => db.close());

  test('the active profile and the startup choice still refresh while the '
      'servers list is being watched', () async {
    // The servers list is open: its stream registered first.
    final listSub = servers.watchAll().listen((_) {});
    addTearDown(listSub.cancel);
    final active = <String>[];
    final startup = <ProfileStartupMode>[];
    final a = profiles.watchActive().listen((p) => active.add(p.id));
    final s = profiles.watchStartupMode().listen(startup.add);
    addTearDown(a.cancel);
    addTearDown(s.cancel);
    await pumpEventQueue();
    final work = (await profiles.create('Work')).valueOrNull!.id;

    await profiles.setActive(work);
    await profiles.setStartupMode(FixedProfile(work));
    await pumpEventQueue();

    expect(active, [defaultProfileId, work]);
    expect(startup.last, FixedProfile(work));
  });

  test('the active connection key follows setActive while the servers list '
      'is being watched', () async {
    Future<String> add(String name) async => (await servers.save(
      ServerDraft(
        name: name,
        kind: ServiceKind.sonarr,
        address: 'https://$name.example',
        credentials: const ServerCredentials(apiKey: 'test-key'),
      ),
    )).valueOrNull!.profile.id;
    final first = await add('first');
    // The servers list is open (the drawer, the Servers screen): its stream
    // registered first.
    final listSub = servers.watchAll().listen((_) {});
    addTearDown(listSub.cancel);
    final keys = <String?>[];
    final k = servers
        .watchConnectionKey(ServiceKind.sonarr)
        .listen((key) => keys.add(key.serverId));
    addTearDown(k.cancel);
    await pumpEventQueue();
    final second = await add('second');
    await pumpEventQueue();

    await servers.setActive(ServiceKind.sonarr, second);
    await pumpEventQueue();

    expect(keys, [first, second]);
  });
}
