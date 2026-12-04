// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:consolarr/features/servers/application/profile_switcher.dart';
import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/application/server_connection.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/data/profile_state_keys.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/settings/application/lock_controller.dart';
import 'package:consolarr/features/torrents/data/torrents_prefs.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:consolarr/src/providers.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:observability/observability.dart';
import 'package:security/security.dart';

class _Navigator implements ProfileNavigator {
  int roots = 0;
  @override
  void goToRoot() => roots++;
}

/// Records whether a client was closed with `force: true`.
class _Adapter implements HttpClientAdapter {
  bool closedForce = false;
  @override
  void close({bool force = false}) => closedForce = force;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString('{}', 200);
}

class _Factory implements SecureHttpClientFactory {
  final Map<String, _Adapter> adapters = {};
  @override
  Dio create(ServerProfile profile) {
    final adapter = adapters[profile.id] = _Adapter();
    return Dio(BaseOptions(baseUrl: profile.baseUri.toString()))
      ..httpClientAdapter = adapter;
  }

  @override
  Dio createPublic(PublicHost host) => throw UnimplementedError(
    'profile switching must never build a public client',
  );
}

class _Locked extends Notifier<bool> {
  @override
  bool build() => false;
  void lock({required bool on}) => state = on;
}

final _lockedFlag = NotifierProvider<_Locked, bool>(_Locked.new);

void main() {
  late AppDatabase db;
  late InMemorySecretStore secrets;
  late InMemoryPinStore pins;
  late _Navigator navigator;
  late _Factory factory;
  late ImageCache images;
  late DiagnosticsLog log;
  late ProviderContainer c;

  // Names are canaries: they must never reach a log line.
  final workName = ['Canary', 'Profile', 'Name'].join('');
  final homeHost = ['canary', 'home'].join('-');
  final workHost = ['canary', 'work'].join('-');

  setUp(() {
    db = AppDatabase.memory();
    secrets = InMemorySecretStore();
    pins = InMemoryPinStore();
    navigator = _Navigator();
    factory = _Factory();
    images = ImageCache();
    log = DiagnosticsLog()
      ..enabled = true
      ..level = LogLevel.debug;
    c = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        databaseProvider.overrideWithValue(db),
        secretStoreProvider.overrideWithValue(secrets),
        pinStoreProvider.overrideWithValue(pins),
        secureHttpClientFactoryProvider.overrideWithValue(factory),
        profileNavigatorProvider.overrideWithValue(navigator),
        profileImageCacheProvider.overrideWithValue(images),
        appLockedProvider.overrideWith((ref) => ref.watch(_lockedFlag)),
        loggerProvider.overrideWithValue(
          AppLogger(diagnostics: log, sink: (_, _) {}),
        ),
      ],
    );
  });
  tearDown(() async {
    c.dispose();
    await db.close();
  });

  Future<ServerEntry> save(
    String host, {
    ServiceKind kind = ServiceKind.sonarr,
    String? name,
  }) async =>
      (await c
              .read(serverRepositoryProvider)
              .save(
                ServerDraft(
                  name: name ?? 'Server $host',
                  kind: kind,
                  address: 'https://$host.example',
                  credentials: ServerCredentials(apiKey: 'key_for_$host'),
                ),
              ))
          .valueOrNull!;

  /// Profile one (the built-in one) holds [homeHost]; profile two holds
  /// [workHost]. Profile one is active.
  Future<({String home, String work, String homeServer, String workServer})>
  twoProfiles() async {
    final profiles = c.read(connectionProfileRepositoryProvider);
    final home = defaultProfileId;
    final homeServer = (await save(homeHost)).profile.id;
    final work = (await profiles.create(workName)).valueOrNull!.id;
    await profiles.setActive(work);
    final workServer = (await save(workHost)).profile.id;
    await profiles.setActive(home);
    return (
      home: home,
      work: work,
      homeServer: homeServer,
      workServer: workServer,
    );
  }

  List<String> lines() => [
    for (var i = 0; i < log.length; i++) log.entryAt(i).message,
  ];

  group('providers', () {
    test('profilesProvider and activeProfileProvider follow the '
        'repository', () async {
      final ids = await twoProfiles();
      final sub1 = c.listen(profilesProvider, (_, _) {});
      final sub2 = c.listen(activeProfileProvider, (_, _) {});
      addTearDown(sub1.close);
      addTearDown(sub2.close);
      expect((await c.read(profilesProvider.future)).length, 2);
      expect((await c.read(activeProfileProvider.future)).id, ids.home);
      await c.read(profileSwitcherProvider).switchTo(ids.work);
      await pumpEventQueue();
      expect(c.read(activeProfileProvider).value?.id, ids.work);
    });

    test('nothing is read or built before it is used', () {
      final throwing = ProviderContainer(
        overrides: [
          databaseProvider.overrideWith(
            (ref) => throw StateError('the database was read'),
          ),
        ],
      );
      addTearDown(throwing.dispose);
      // Reading the switcher or the epoch touches no storage.
      throwing.read(profileSwitcherProvider);
      expect(throwing.read(profileEpochProvider), 0);
      expect(
        throwing.read(connectionProfileRepositoryProvider.exists),
        isFalse,
      );
      expect(throwing.read(profilesProvider.exists), isFalse);
      expect(throwing.read(activeProfileProvider.exists), isFalse);
      expect(throwing.read(serverRepositoryProvider.exists), isFalse);
    });
  });

  group('ProfileSwitcher.switchTo', () {
    test('writes the active profile, clears images, goes to the root, '
        'bumps the epoch and logs once', () async {
      final ids = await twoProfiles();
      // A decoded and a live image of the old profile.
      images.putIfAbsent(
        'old',
        () => OneFrameImageStreamCompleter(Completer<ImageInfo>().future),
      );
      expect(images.pendingImageCount, 1);
      expect(images.liveImageCount, 1);

      final result = await c.read(profileSwitcherProvider).switchTo(ids.work);

      expect(result, ProfileSwitchResult.switched);
      final active = await c
          .read(connectionProfileRepositoryProvider)
          .watchActive()
          .first;
      expect(active.id, ids.work);
      expect(images.pendingImageCount, 0);
      expect(images.currentSize, 0);
      expect(images.liveImageCount, 0);
      expect(navigator.roots, 1);
      expect(c.read(profileEpochProvider), 1);
      final switchLines = lines().where((l) => l.startsWith('profile_switch'));
      expect(switchLines, hasLength(1));
    });

    test(
      'the active profile written is the stored one (written once)',
      () async {
        final ids = await twoProfiles();
        await c.read(profileSwitcherProvider).switchTo(ids.work);
        final rows = await (db.select(
          db.appStateRows,
        )..where((r) => r.key.equals(ProfileStateKeys.active))).get();
        expect(rows.single.value, ids.work);
      },
    );

    test('the same profile or an unknown id changes nothing', () async {
      final ids = await twoProfiles();
      images.putIfAbsent(
        'kept',
        () => OneFrameImageStreamCompleter(Completer<ImageInfo>().future),
      );
      final switcher = c.read(profileSwitcherProvider);
      expect(
        await switcher.switchTo(ids.home),
        ProfileSwitchResult.alreadyActive,
      );
      expect(
        await switcher.switchTo('no-such-profile'),
        ProfileSwitchResult.unknownProfile,
      );
      expect(navigator.roots, 0);
      expect(c.read(profileEpochProvider), 0);
      expect(images.pendingImageCount, 1, reason: 'images are kept');
      expect(lines().where((l) => l.startsWith('profile_switch')), isEmpty);
      expect(
        (await c.read(connectionProfileRepositoryProvider).watchActive().first)
            .id,
        ids.home,
      );
    });

    test('while the app is locked a switch is refused and changes nothing; '
        'after the unlock it works', () async {
      final ids = await twoProfiles();
      final switcher = c.read(profileSwitcherProvider);
      c.read(_lockedFlag.notifier).lock(on: true);
      expect(await switcher.switchTo(ids.work), ProfileSwitchResult.locked);
      expect(navigator.roots, 0);
      expect(c.read(profileEpochProvider), 0);
      expect(
        (await c.read(connectionProfileRepositoryProvider).watchActive().first)
            .id,
        ids.home,
      );
      expect(lines().where((l) => l.startsWith('profile_switch')), isEmpty);

      c.read(_lockedFlag.notifier).lock(on: false);
      expect(await switcher.switchTo(ids.work), ProfileSwitchResult.switched);
    });

    test(
      'a lock that engages while the switch is queued still refuses',
      () async {
        final ids = await twoProfiles();
        final switcher = c.read(profileSwitcherProvider);
        final pending = switcher.switchTo(ids.work);
        c.read(_lockedFlag.notifier).lock(on: true);
        expect(await pending, ProfileSwitchResult.locked);
        expect(
          (await c
                  .read(connectionProfileRepositoryProvider)
                  .watchActive()
                  .first)
              .id,
          ids.home,
        );
      },
    );

    test('switching twice quickly leaves only the last profile (the first '
        'target never becomes active)', () async {
      final ids = await twoProfiles();
      final repo = c.read(connectionProfileRepositoryProvider);
      final third = (await repo.create('Third')).valueOrNull!.id;
      final seen = <String>[];
      final sub = repo.watchActive().listen((p) => seen.add(p.id));
      addTearDown(sub.cancel);
      await pumpEventQueue();
      final switcher = c.read(profileSwitcherProvider);

      final first = switcher.switchTo(third);
      final second = switcher.switchTo(ids.work);
      expect(await first, ProfileSwitchResult.superseded);
      expect(await second, ProfileSwitchResult.switched);
      await pumpEventQueue();

      expect(seen, [ids.home, ids.work], reason: '$third was never active');
      expect(navigator.roots, 1);
      expect(c.read(profileEpochProvider), 1);
      expect(
        lines().where((l) => l.startsWith('profile_switch')),
        hasLength(1),
      );
    });

    test(
      'switching away and straight back ends on the first profile',
      () async {
        final ids = await twoProfiles();
        final switcher = c.read(profileSwitcherProvider);
        final away = switcher.switchTo(ids.work);
        final back = switcher.switchTo(ids.home);
        expect(await away, ProfileSwitchResult.superseded);
        expect(await back, ProfileSwitchResult.alreadyActive);
        expect(
          (await c
                  .read(connectionProfileRepositoryProvider)
                  .watchActive()
                  .first)
              .id,
          ids.home,
        );
      },
    );
  });

  group('the log line', () {
    test('is closed: no profile name, id, host or punctuation, and the strict '
        'scrubber leaves it unchanged', () async {
      final ids = await twoProfiles();
      await c.read(profileSwitcherProvider).switchTo(ids.work);
      final line = lines().singleWhere((l) => l.startsWith('profile_switch'));
      for (final canary in [
        workName,
        homeHost,
        workHost,
        ids.work,
        ids.homeServer,
        ids.workServer,
        'example',
      ]) {
        expect(line, isNot(contains(canary)));
      }
      for (final ch in ['/', '.', ':']) {
        expect(line, isNot(contains(ch)));
      }
      expect(const DiagnosticsScrubber().scrub(line), line);
      expect(line, isNot(contains('REDACTED')));
      expect(line, matches(RegExp(r'^profile_switch profiles=(1|2|3-5|6\+)$')));
    });
  });

  group('isolation by construction', () {
    test('a switch rebuilds every kind\'s connection and closes the old '
        'client with force', () async {
      final ids = await twoProfiles();
      final keep = c.listen(
        activeConnectionProvider(ServiceKind.sonarr),
        (_, _) {},
      );
      addTearDown(keep.close);
      final before = (await c.read(
        activeConnectionProvider(ServiceKind.sonarr).future,
      ))!;
      expect(before.profile.id, ids.homeServer);

      await c.read(profileSwitcherProvider).switchTo(ids.work);
      final after = (await c.read(
        activeConnectionProvider(ServiceKind.sonarr).future,
      ))!;

      expect(after.profile.id, ids.workServer);
      expect(after.dio, isNot(same(before.dio)));
      expect(factory.adapters[ids.homeServer]!.closedForce, isTrue);
      expect(factory.adapters[ids.workServer]!.closedForce, isFalse);
      // The new client carries only the new server's credentials.
      expect(
        after.dio.options.headers.values,
        isNot(contains('key_for_$homeHost')),
      );
      expect(after.dio.options.baseUrl, contains(workHost));
    });

    test('a profile without a server of the kind has no connection (never '
        'the other profile\'s)', () async {
      final ids = await twoProfiles();
      final empty =
          (await c.read(connectionProfileRepositoryProvider).create('Empty'))
              .valueOrNull!;
      final keep = c.listen(
        activeConnectionProvider(ServiceKind.sonarr),
        (_, _) {},
      );
      addTearDown(keep.close);
      expect(
        (await c.read(activeConnectionProvider(ServiceKind.sonarr).future))
            ?.profile
            .id,
        ids.homeServer,
      );
      await c.read(profileSwitcherProvider).switchTo(empty.id);
      expect(
        await c.read(activeConnectionProvider(ServiceKind.sonarr).future),
        isNull,
      );
    });

    test('the server list shows only the active profile\'s servers', () async {
      final ids = await twoProfiles();
      final sub = c.listen(serversProvider, (_, _) {});
      addTearDown(sub.close);
      expect((await c.read(serversProvider.future)).map((e) => e.profile.id), [
        ids.homeServer,
      ]);
      await c.read(profileSwitcherProvider).switchTo(ids.work);
      await pumpEventQueue();
      expect((await c.read(serversProvider.future)).map((e) => e.profile.id), [
        ids.workServer,
      ]);
    });

    test('TOFU pins stay per server: a switch neither moves nor clears '
        'them', () async {
      final ids = await twoProfiles();
      final homeKey = PinKey(
        profileId: ids.homeServer,
        host: '$homeHost.example',
        port: 443,
      );
      final workKey = PinKey(
        profileId: ids.workServer,
        host: '$workHost.example',
        port: 443,
      );
      final homePin = CertificateFingerprint.parse(
        List.filled(32, 'ab').join(),
      );
      final workPin = CertificateFingerprint.parse(
        List.filled(32, 'cd').join(),
      );
      await pins.write(
        homeKey,
        homePin,
        UserPinConfirmation.userAccepted(key: homeKey, fingerprint: homePin),
      );
      await pins.write(
        workKey,
        workPin,
        UserPinConfirmation.userAccepted(key: workKey, fingerprint: workPin),
      );

      final switcher = c.read(profileSwitcherProvider);
      await switcher.switchTo(ids.work);
      await switcher.switchTo(ids.home);

      expect(await pins.read(homeKey), homePin);
      expect(await pins.read(workKey), workPin);
      // One server's pin never answers for the other server's key.
      final crossed = PinKey(
        profileId: ids.workServer,
        host: '$homeHost.example',
        port: 443,
      );
      expect(await pins.read(crossed), isNull);
    });

    test('secrets and server rows of the inactive profile are untouched by a '
        'switch', () async {
      final ids = await twoProfiles();
      final before = await secrets.read('${ids.homeServer}/api_key');
      await c.read(profileSwitcherProvider).switchTo(ids.work);
      expect(await secrets.read('${ids.homeServer}/api_key'), before);
      expect(await secrets.read('${ids.workServer}/api_key'), isNotNull);
      final everything = await c
          .read(serverRepositoryProvider)
          .watchEverything()
          .first;
      expect(everything.map((e) => e.profile.id).toSet(), {
        ids.homeServer,
        ids.workServer,
      });
    });
  });

  group('deleting the active profile hands over like a switch', () {
    var baseEpoch = 0;
    var baseSwitchLines = 0;
    int switchLines() =>
        lines().where((l) => l.startsWith('profile_switch')).length;

    Future<ServiceKind?> live() => TorrentsPrefs(db).readLiveSelectedKind();

    /// Home (active) has chosen qBittorrent, work has chosen Transmission.
    Future<({String home, String work})> chosen() async {
      final ids = await twoProfiles();
      final prefs = TorrentsPrefs(db);
      final switcher = c.read(profileSwitcherProvider);
      await switcher.switchTo(ids.work);
      await prefs.writeLiveSelectedKind(ServiceKind.transmission);
      await switcher.switchTo(ids.home);
      await prefs.writeLiveSelectedKind(ServiceKind.qbittorrent);
      // The set-up switches count; only what follows is under test.
      navigator.roots = 0;
      baseEpoch = c.read(profileEpochProvider);
      baseSwitchLines = switchLines();
      return (home: ids.home, work: ids.work);
    }

    test('the repository alone moves the live torrent kind to the fallback '
        'profile\'s own choice', () async {
      final ids = await chosen();
      final outcome = await c
          .read(connectionProfileRepositoryProvider)
          .delete(ids.home, MoveServersTo(ids.work));
      expect(outcome, ProfileDeleteOutcome.deleted);
      expect(await live(), ServiceKind.transmission);
    });

    test('a fallback profile without a choice shows none, never the deleted '
        'profile\'s', () async {
      final ids = await twoProfiles();
      await TorrentsPrefs(db).writeLiveSelectedKind(ServiceKind.deluge);
      await c
          .read(connectionProfileRepositoryProvider)
          .delete(ids.home, MoveServersTo(ids.work));
      expect(await live(), isNull);
    });

    test('the switcher also drops images, bumps the epoch, goes to the root '
        'and logs once', () async {
      final ids = await chosen();
      images.putIfAbsent(
        'old',
        () => OneFrameImageStreamCompleter(Completer<ImageInfo>().future),
      );

      final outcome = await c
          .read(profileSwitcherProvider)
          .deleteProfile(ids.home, MoveServersTo(ids.work));

      expect(outcome, ProfileDeleteOutcome.deleted);
      expect(
        (await c.read(connectionProfileRepositoryProvider).watchActive().first)
            .id,
        ids.work,
      );
      expect(await live(), ServiceKind.transmission);
      expect(images.pendingImageCount, 0);
      expect(images.liveImageCount, 0);
      expect(c.read(profileEpochProvider), baseEpoch + 1);
      expect(navigator.roots, 1);
      expect(switchLines(), baseSwitchLines + 1);
    });

    test('the old profile\'s clients close with force', () async {
      final ids = await twoProfiles();
      final keep = c.listen(
        activeConnectionProvider(ServiceKind.sonarr),
        (_, _) {},
      );
      addTearDown(keep.close);
      await c.read(activeConnectionProvider(ServiceKind.sonarr).future);

      await c
          .read(profileSwitcherProvider)
          .deleteProfile(ids.home, const DeleteServers());

      final after = (await c.read(
        activeConnectionProvider(ServiceKind.sonarr).future,
      ))!;
      expect(after.profile.id, ids.workServer);
      expect(factory.adapters[ids.homeServer]!.closedForce, isTrue);
    });

    test(
      'deleting a profile that is not active changes nothing on screen',
      () async {
        final ids = await chosen();
        images.putIfAbsent(
          'kept',
          () => OneFrameImageStreamCompleter(Completer<ImageInfo>().future),
        );
        final outcome = await c
            .read(profileSwitcherProvider)
            .deleteProfile(ids.work, MoveServersTo(ids.home));
        expect(outcome, ProfileDeleteOutcome.deleted);
        expect(await live(), ServiceKind.qbittorrent);
        expect(images.pendingImageCount, 1);
        expect(c.read(profileEpochProvider), baseEpoch);
        expect(navigator.roots, 0);
        expect(switchLines(), baseSwitchLines);
      },
    );

    test('a refused delete hands nothing over', () async {
      final ids = await chosen();
      final switcher = c.read(profileSwitcherProvider);
      expect(
        await switcher.deleteProfile(ids.home, MoveServersTo(ids.home)),
        ProfileDeleteOutcome.invalidTarget,
      );
      expect(
        await switcher.deleteProfile('no-such-profile', const DeleteServers()),
        ProfileDeleteOutcome.unknownProfile,
      );
      expect(await live(), ServiceKind.qbittorrent);
      expect(c.read(profileEpochProvider), baseEpoch);
      expect(navigator.roots, 0);
    });
  });

  group('selected torrent kind per profile', () {
    Future<ServiceKind?> live() => TorrentsPrefs(db).readLiveSelectedKind();

    test('each profile keeps its own choice across switches', () async {
      final ids = await twoProfiles();
      final prefs = TorrentsPrefs(db);
      final switcher = c.read(profileSwitcherProvider);

      // The shell's switcher writes the live key for the active profile.
      await prefs.writeLiveSelectedKind(ServiceKind.qbittorrent);
      await switcher.switchTo(ids.work);
      expect(await live(), isNull, reason: 'the work profile has no choice');

      await prefs.writeLiveSelectedKind(ServiceKind.transmission);
      await switcher.switchTo(ids.home);
      expect(await live(), ServiceKind.qbittorrent);

      await switcher.switchTo(ids.work);
      expect(await live(), ServiceKind.transmission);
    });

    test('the choice is stored under the profile-scoped key', () async {
      final ids = await twoProfiles();
      final prefs = TorrentsPrefs(db);
      await prefs.writeLiveSelectedKind(ServiceKind.deluge);
      await c.read(profileSwitcherProvider).switchTo(ids.work);
      final row =
          await (db.select(db.appStateRows)..where(
                (r) => r.key.equals(
                  ProfileStateKeys.selectedKind(ids.home, 'torrents'),
                ),
              ))
              .getSingle();
      expect(row.value, 'deluge');
    });

    test('torrents view default and poll interval stay device-wide', () async {
      final ids = await twoProfiles();
      final prefs = TorrentsPrefs(db);
      await prefs.writePollSeconds(10);
      await c.read(profileSwitcherProvider).switchTo(ids.work);
      expect(await prefs.readPollSeconds(), 10);
    });
  });
}
