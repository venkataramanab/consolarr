// SPDX-License-Identifier: GPL-3.0-or-later

// What must not survive a profile switch: the old torrent client's session
// (L1), and any request to the old profile's servers (L4).

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:consolarr/features/dashboard/application/dashboard_models.dart';
import 'package:consolarr/features/dashboard/application/dashboard_providers.dart';
import 'package:consolarr/features/dashboard/data/arr_sources.dart';
import 'package:consolarr/features/dashboard/data/torrent_source.dart';
import 'package:consolarr/features/servers/application/profile_switcher.dart';
import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/settings/application/lock_controller.dart';
import 'package:consolarr/features/torrents/application/torrent_client_registry.dart';
import 'package:consolarr/features/torrents/application/torrents_providers.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:consolarr/src/providers.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:security/security.dart';
import 'package:torrent_clients/torrent_clients.dart';

import '../dashboard/support.dart';

class _Navigator implements ProfileNavigator {
  @override
  void goToRoot() {}
}

/// Answers like a server of [kind] and records, per request, the cookie it
/// carried. Deluge hands out [cookie] at login.
class _Origin implements HttpClientAdapter {
  _Origin(this.kind, {this.cookie});

  final ServiceKind kind;
  final String? cookie;
  final List<RequestOptions> requests = [];

  /// The `Cookie` header of each request, in order (`null` for none).
  List<String?> get cookies => [
    for (final r in requests) r.headers['Cookie'] as String?,
  ];

  ResponseBody _json(Object body, {Map<String, List<String>>? headers}) =>
      ResponseBody.fromString(
        jsonEncode(body),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
          ...?headers,
        },
      );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final path = options.uri.path;
    switch (kind) {
      case ServiceKind.sonarr:
        if (path.endsWith('queue') || path.endsWith('history')) {
          // Historical data fails on purpose: a retry has something to do.
          if (path.endsWith('history')) {
            return ResponseBody.fromString('no', 500);
          }
          return _json(page(const []));
        }
        return _json(const <Object?>[]);
      case ServiceKind.qbittorrent:
        if (path.endsWith('auth/login')) {
          return ResponseBody.fromString(
            'Ok.',
            200,
            headers: {
              'set-cookie': ['SID=x; path=/'],
            },
          );
        }
        if (path.endsWith('torrents/info')) return _json(const <Object?>[]);
        return _json({
          'dl_info_speed': 1,
          'up_info_speed': 1,
          'dl_info_data': 0,
          'up_info_data': 0,
        });
      case ServiceKind.deluge:
        final method = jsonDecode(options.data as String)['method'];
        Object? result = true;
        if (method == 'core.get_enabled_plugins') result = <String>[];
        if (method == 'core.get_torrents_status') result = <String, Object?>{};
        if (method == 'core.get_session_status') {
          result = {'payload_download_rate': 1, 'payload_upload_rate': 1};
        }
        return _json(
          {'result': result, 'error': null, 'id': 1},
          headers: method == 'auth.login'
              ? {
                  'set-cookie': ['_session_id=$cookie; Path=/'],
                }
              : null,
        );
      default:
        return ResponseBody.fromString('no', 404);
    }
  }

  @override
  void close({bool force = false}) {}
}

class _Factory implements SecureHttpClientFactory {
  /// One origin per host.
  final Map<String, _Origin> origins = {};

  @override
  Dio create(ServerProfile profile) =>
      Dio(BaseOptions(baseUrl: profile.baseUri.toString()))
        ..httpClientAdapter = origins[profile.baseUri.host]!;

  @override
  Dio createPublic(PublicHost host) =>
      throw UnsupportedError('no public hosts in this test');
}

/// A real client that counts `forgetSession` calls.
class _Spy implements TorrentClient {
  _Spy(this.inner);

  final TorrentClient inner;
  int forgotten = 0;

  @override
  ServiceKind get kind => inner.kind;
  @override
  TorrentCapabilities get capabilities => inner.capabilities;
  @override
  void forgetSession() {
    forgotten++;
    inner.forgetSession();
  }

  @override
  Future<Result<String>> fetchVersion() => inner.fetchVersion();
  @override
  Future<Result<List<Torrent>>> listTorrents() => inner.listTorrents();
  @override
  Future<Result<TransferInfo>> transferInfo() => inner.transferInfo();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('not used by this test');
}

void main() {
  late AppDatabase db;
  late _Factory factory;
  late ImageCache images;
  late ProviderContainer c;
  late Env env;
  final spies = <_Spy>[];
  final originalFactories = Map.of(torrentClientFactories);

  final homeCookie = ['canary', 'home', 'session'].join('-');
  final workCookie = ['canary', 'work', 'session'].join('-');

  Future<String> save(String host, ServiceKind kind, {_Origin? origin}) async {
    factory.origins['$host.example'] = origin ?? _Origin(kind);
    final saved = await c
        .read(serverRepositoryProvider)
        .save(
          ServerDraft(
            name: 'Server $host',
            kind: kind,
            address: 'https://$host.example',
            authMode: kind == ServiceKind.sonarr
                ? AuthMode.apiKey
                : AuthMode.basic,
            credentials: kind == ServiceKind.sonarr
                ? ServerCredentials(apiKey: List.filled(8, 'a').join())
                : ServerCredentials(
                    username: 'user',
                    password: List.filled(8, 'b').join(),
                  ),
          ),
        );
    return saved.valueOrNull!.profile.id;
  }

  /// Runs [body] with `home` the active profile and `work` the other one,
  /// each holding servers made by [seed] for the given host suffix.
  Future<({String home, String work})> twoProfiles(
    Future<void> Function(String side) seed,
  ) async {
    final profiles = c.read(connectionProfileRepositoryProvider);
    await seed('home');
    final work = (await profiles.create('Work')).valueOrNull!.id;
    await profiles.setActive(work);
    await seed('work');
    await profiles.setActive(defaultProfileId);
    return (home: defaultProfileId, work: work);
  }

  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      await pumpEventQueue();
    }
  }

  setUp(() {
    db = AppDatabase.memory();
    factory = _Factory();
    images = ImageCache();
    spies.clear();
    env = Env(now: () => fixedNow);
    c = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        ...env.overrides(
          realConnections: true,
          sources: {
            ServiceKind.sonarr: sonarrDashboardSource,
            ServiceKind.qbittorrent: torrentDashboardSource(
              ServiceKind.qbittorrent,
            ),
          },
        ),
        databaseProvider.overrideWithValue(db),
        secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        pinStoreProvider.overrideWithValue(InMemoryPinStore()),
        secureHttpClientFactoryProvider.overrideWithValue(factory),
        profileNavigatorProvider.overrideWithValue(_Navigator()),
        profileImageCacheProvider.overrideWithValue(images),
        appLockedProvider.overrideWith((ref) => false),
      ],
    );
  });

  tearDown(() async {
    c.dispose();
    await db.close();
    torrentClientFactories
      ..clear()
      ..addAll(originalFactories);
  });

  /// Wraps the real factory of [kind] so every client it builds is counted.
  void spyOn(ServiceKind kind) {
    final real = originalFactories[kind]!;
    torrentClientFactories[kind] = (context) {
      final spy = _Spy(real(context));
      spies.add(spy);
      return spy;
    };
  }

  group('the old torrent client forgets its session at a switch', () {
    for (final kind in [
      ServiceKind.qbittorrent,
      ServiceKind.transmission,
      ServiceKind.deluge,
    ]) {
      test('${kind.name}: forgetSession runs once on the old client, never on '
          'the new one', () async {
        spyOn(kind);
        final ids = await twoProfiles((side) => save('$side-host', kind));
        final keep = c.listen(torrentClientProvider, (_, _) {});
        addTearDown(keep.close);

        final first = (await c.read(torrentClientProvider.future))!;
        expect(spies, hasLength(1));
        expect(first, same(spies.single));
        expect(spies.single.forgotten, 0);

        // Same host name on both sides is not allowed to matter: the second
        // profile's server is a different one.
        await c.read(profileSwitcherProvider).switchTo(ids.work);
        final second = (await c.read(torrentClientProvider.future))!;

        expect(second, isNot(same(first)));
        expect(spies, hasLength(2));
        expect(spies.first.forgotten, 1, reason: 'the old client forgets');
        expect(spies.last.forgotten, 0, reason: 'the new one keeps its own');
      });
    }

    test('Deluge: the old cookie never reaches the new profile\'s server and '
        'the new client logs in first', () async {
      spyOn(ServiceKind.deluge);
      final homeOrigin = _Origin(ServiceKind.deluge, cookie: homeCookie);
      final workOrigin = _Origin(ServiceKind.deluge, cookie: workCookie);
      final ids = await twoProfiles(
        (side) => save(
          '$side-deluge',
          ServiceKind.deluge,
          origin: side == 'home' ? homeOrigin : workOrigin,
        ),
      );
      final keep = c.listen(torrentClientProvider, (_, _) {});
      addTearDown(keep.close);

      final old = (await c.read(torrentClientProvider.future))!;
      expect(spies, hasLength(1));
      expect(old, same(spies.single), reason: 'the recording client is live');
      expect(spies.single.forgotten, 0, reason: 'nothing forgotten yet');
      expect((await old.listTorrents()).isOk, isTrue);
      expect(
        homeOrigin.cookies.whereType<String>().any(
          (v) => v.contains(homeCookie),
        ),
        isTrue,
        reason: 'the old client carried its own cookie after the login',
      );

      await c.read(profileSwitcherProvider).switchTo(ids.work);
      final fresh = (await c.read(torrentClientProvider.future))!;
      expect((await fresh.listTorrents()).isOk, isTrue);

      expect(workOrigin.requests, isNotEmpty);
      expect(workOrigin.cookies.first, isNull, reason: 'logs in first');
      expect(
        workOrigin.cookies.whereType<String>().any(
          (v) => v.contains(homeCookie),
        ),
        isFalse,
      );
      // The client that carried the old cookie is the one told to forget its
      // session, exactly once; the new one is not touched.
      expect(spies, hasLength(2));
      expect(spies.first, same(old));
      expect(spies.first.forgotten, 1);
      expect(spies.last.forgotten, 0);
    });
  });

  group('after A to B no request goes to the profile that was left', () {
    test('dashboard refreshes of every trigger, card retries and torrent list '
        'refreshes only reach the new profile', () async {
      final ids = await twoProfiles((side) async {
        await save('$side-sonarr', ServiceKind.sonarr);
        await save('$side-qbit', ServiceKind.qbittorrent);
      });
      final dashboard = c.listen(dashboardProvider, (_, _) {});
      final list = c.listen(torrentListProvider, (_, _) {});
      addTearDown(dashboard.close);
      addTearDown(list.close);
      await settle();

      int fromA() =>
          factory.origins['home-sonarr.example']!.requests.length +
          factory.origins['home-qbit.example']!.requests.length;
      int fromB() =>
          factory.origins['work-sonarr.example']!.requests.length +
          factory.origins['work-qbit.example']!.requests.length;
      expect(
        factory.origins['home-sonarr.example']!.requests,
        isNotEmpty,
        reason: 'the dashboard did ask A before the switch',
      );
      expect(
        factory.origins['home-qbit.example']!.requests,
        isNotEmpty,
        reason: 'the torrent list did ask A before the switch',
      );

      expect(
        await c.read(profileSwitcherProvider).switchTo(ids.work),
        ProfileSwitchResult.switched,
      );
      await settle();
      final atSwitch = fromA();
      final bBefore = fromB();
      expect(bBefore, greaterThan(0), reason: 'B is asked after the switch');

      final notifier = c.read(dashboardProvider.notifier);
      for (final trigger in DashboardTrigger.values) {
        await notifier.refresh(trigger);
      }
      for (final card in DashboardCard.values) {
        await notifier.retry(card);
      }
      final torrents = c.read(torrentListProvider.notifier);
      await torrents.refresh();
      await torrents.refresh(quiet: true);
      await settle();

      expect(fromB(), greaterThan(bBefore), reason: 'the refreshes ran');
      expect(fromA(), atSwitch, reason: 'nothing more went to A');
    });
  });
}
