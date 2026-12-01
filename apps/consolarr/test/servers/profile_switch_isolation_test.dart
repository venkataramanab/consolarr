// SPDX-License-Identifier: GPL-3.0-or-later

// Two real local HTTP servers, one per profile, on the app's own providers:
// after a switch nothing reaches the first server, no session of the first
// profile is sent to the second, a request in flight is dropped and the
// dashboard shows only the new profile.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:consolarr/features/dashboard/application/dashboard_models.dart';
import 'package:consolarr/features/dashboard/application/dashboard_providers.dart';
import 'package:consolarr/features/dashboard/data/arr_sources.dart';
import 'package:consolarr/features/servers/application/profile_switcher.dart';
import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/application/server_connection.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/settings/application/lock_controller.dart';
import 'package:consolarr/features/torrents/application/torrents_providers.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:consolarr/src/first_frame.dart';
import 'package:consolarr/src/providers.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:observability/observability.dart';
import 'package:security/security.dart';

import '../dashboard/support.dart' as dash;

/// One request as the origin saw it.
class _Seen {
  _Seen(this.method, this.path, this.headers);
  final String method;
  final String path;
  final Map<String, String> headers;
}

/// A local origin that records every request and can hold its answers.
class _Origin {
  _Origin(this._server, this.respond) {
    _server.listen(_handle);
  }

  static Future<_Origin> start(
    Future<void> Function(HttpRequest request, _Origin origin) respond,
  ) async =>
      _Origin(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), respond);

  final HttpServer _server;
  final Future<void> Function(HttpRequest, _Origin) respond;
  final List<_Seen> seen = [];

  /// While set, answers wait for it.
  Completer<void>? gate;

  int get port => _server.port;
  String get address => 'http://127.0.0.1:$port';

  int count(String pathEnd) =>
      seen.where((s) => s.path.endsWith(pathEnd)).length;

  Future<void> _handle(HttpRequest request) async {
    seen.add(
      _Seen(request.method, request.uri.path, {
        for (final name in _names(request.headers))
          name: request.headers.value(name)!,
      }),
    );
    try {
      final held = gate;
      if (held != null) await held.future;
      await respond(request, this);
    } on Object {
      // The client went away (its connection was closed).
    } finally {
      try {
        await request.response.close();
      } on Object {
        // Already closed.
      }
    }
  }

  static List<String> _names(HttpHeaders h) {
    final names = <String>[];
    h.forEach((name, _) => names.add(name));
    return names;
  }

  Future<void> close() => _server.close(force: true);
}

void _json(HttpRequest r, Object body, {int status = 200}) {
  r.response
    ..statusCode = status
    ..headers.contentType = ContentType.json
    ..write(jsonEncode(body));
}

/// `expect` of the test package needs a running test; the scenarios run in
/// an isolate without one, so a failed check throws a plain error.
void _expect(Object? actual, Object? matcher, {String? reason}) {
  final m = wrapMatcher(matcher);
  if (m.matches(actual, <Object?, Object?>{})) return;
  final d = StringDescription();
  m.describe(d);
  throw StateError('expected: $d\n  actual: $actual\n  ${reason ?? ''}');
}

class _Done extends FirstFrameDone {
  @override
  bool build() => true;
}

/// Waits (in real time) until [condition] holds.
Future<void> until(FutureOr<bool> Function() condition, {String? why}) async {
  final end = DateTime.now().add(const Duration(seconds: 10));
  while (!await condition()) {
    if (DateTime.now().isAfter(end)) fail('timed out: ${why ?? ''}');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

typedef _Register = void Function(String, Future<void> Function());
typedef _Hook = void Function(FutureOr<void> Function());
typedef _Group = void Function(String, void Function());

/// The scenarios. Each runs in its own isolate (see [main]): the test binding
/// replaces `HttpClient` in the test isolate, and the app's secure client
/// must talk to real sockets. [test], [group] and the two hooks are
/// parameters so the same bodies register in the test run and execute in the
/// isolate.
void _scenarios(
  _Register test,
  _Group group,
  _Hook setUp,
  _Hook tearDown,
  _Hook addTearDown,
) {
  late AppDatabase db;
  late _Origin a;
  late _Origin b;
  late ProviderContainer c;
  late String profileOne;
  late String profileTwo;

  // Session values are minted at run time, never written as literals.
  final sessionA = ['session', 'of', 'profile', 'one'].join('_');
  final sessionB = ['session', 'of', 'profile', 'two'].join('_');

  Future<void> start(
    Future<void> Function(HttpRequest, _Origin) answerA,
    Future<void> Function(HttpRequest, _Origin) answerB, {
    List<Override> extra = const [],
  }) async {
    a = await _Origin.start(answerA);
    b = await _Origin.start(answerB);
    db = AppDatabase.memory();
    c = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        databaseProvider.overrideWithValue(db),
        secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        pinStoreProvider.overrideWithValue(InMemoryPinStore()),
        // The real factory: the real redirect, cleartext and header rules.
        secureHttpClientFactoryProvider.overrideWith(
          (ref) =>
              DefaultSecureHttpClientFactory(pins: ref.watch(pinStoreProvider)),
        ),
        profileNavigatorProvider.overrideWithValue(_NoNavigator()),
        profileImageCacheProvider.overrideWithValue(ImageCache()),
        appLockedProvider.overrideWithValue(false),
        loggerProvider.overrideWithValue(AppLogger(sink: (_, _) {})),
        ...extra,
      ],
    );
  }

  /// Profile one holds a server at [a], profile two a server at [b]; profile
  /// one is active. Returns the two server ids.
  Future<({String a, String b})> servers(
    ServiceKind kind, {
    AuthMode auth = AuthMode.apiKey,
  }) async {
    final profiles = c.read(connectionProfileRepositoryProvider);
    final repo = c.read(serverRepositoryProvider);
    ServerDraft draft(String name, _Origin o, String secret) => ServerDraft(
      name: name,
      kind: kind,
      address: o.address,
      allowCleartext: true,
      authMode: auth,
      credentials: auth == AuthMode.basic
          ? ServerCredentials(username: 'user', password: 'pass_$secret')
          : ServerCredentials(apiKey: 'key_$secret'),
    );
    profileOne = defaultProfileId;
    final idA = (await repo.save(draft('First', a, 'one'))).valueOrNull!;
    profileTwo = (await profiles.create('Second')).valueOrNull!.id;
    await profiles.setActive(profileTwo);
    final idB = (await repo.save(draft('Second', b, 'two'))).valueOrNull!;
    await profiles.setActive(profileOne);
    return (a: idA.profile.id, b: idB.profile.id);
  }

  tearDown(() async {
    c.dispose();
    await db.close();
    await a.close();
    await b.close();
  });

  Future<void> ok(HttpRequest r, _Origin _) async => _json(r, {'ok': true});

  test('after the switch zero requests reach the first origin, not even from '
      'the client that was open', () async {
    await start(ok, ok);
    final ids = await servers(ServiceKind.sonarr);
    final keep = c.listen(
      activeConnectionProvider(ServiceKind.sonarr),
      (_, _) {},
    );
    addTearDown(keep.close);
    final old = (await c.read(
      activeConnectionProvider(ServiceKind.sonarr).future,
    ))!;
    _expect(old.profile.id, ids.a);
    await old.dio.get<Object>('/api/v3/system/status');
    _expect(a.seen, hasLength(1));
    _expect(a.seen.single.headers['x-api-key'], 'key_one');

    _expect(
      await c.read(profileSwitcherProvider).switchTo(profileTwo),
      ProfileSwitchResult.switched,
    );
    final now = (await c.read(
      activeConnectionProvider(ServiceKind.sonarr).future,
    ))!;
    _expect(now.profile.id, ids.b);
    await now.dio.get<Object>('/api/v3/system/status');

    // The client of the old profile is closed: using it fails locally.
    Object? useOfOld;
    try {
      await old.dio.get<Object>('/api/v3/system/status');
    } on Object catch (e) {
      useOfOld = e;
    }
    _expect(useOfOld, isA<DioException>(), reason: 'the old client is closed');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    _expect(a.seen, hasLength(1), reason: 'nothing after the switch');
    _expect(b.seen, hasLength(1));
    // B's request carries B's key only.
    _expect(b.seen.single.headers['x-api-key'], 'key_two');
    for (final s in b.seen) {
      _expect(s.headers.values.join(' '), isNot(contains('key_one')));
    }
  });

  test('a request in flight at switch time is dropped and its result is '
      'ignored', () async {
    await start(ok, ok);
    await servers(ServiceKind.sonarr);
    final keep = c.listen(
      activeConnectionProvider(ServiceKind.sonarr),
      (_, _) {},
    );
    addTearDown(keep.close);
    final old = (await c.read(
      activeConnectionProvider(ServiceKind.sonarr).future,
    ))!;
    final hold = Completer<void>();
    a.gate = hold;
    Object? outcome;
    final inFlight = old.dio
        .get<Object>('/api/v3/system/status')
        .then<void>((r) => outcome = r, onError: (Object e) => outcome = e);
    await until(() => a.seen.isNotEmpty, why: 'A got the request');

    await c.read(profileSwitcherProvider).switchTo(profileTwo);
    hold.complete();
    await inFlight;

    _expect(outcome, isA<DioException>(), reason: 'no response is delivered');
    final now = (await c.read(
      activeConnectionProvider(ServiceKind.sonarr).future,
    ))!;
    _expect(now.dio.options.baseUrl, b.address);
  });

  test('a qBittorrent session cookie of the first profile is never sent to '
      'the second', () async {
    Future<void> qbit(HttpRequest r, _Origin o, String cookie) async {
      final path = r.uri.path;
      if (path.endsWith('/auth/login')) {
        r.response
          ..statusCode = 200
          ..headers.add('set-cookie', 'SID=$cookie; path=/')
          ..write('Ok.');
      } else {
        r.response
          ..statusCode = 200
          ..write('v5.0.0');
      }
    }

    await start((r, o) => qbit(r, o, sessionA), (r, o) => qbit(r, o, sessionB));
    await servers(ServiceKind.qbittorrent, auth: AuthMode.basic);
    final keep = c.listen(torrentClientProvider, (_, _) {});
    addTearDown(keep.close);

    final first = (await c.read(torrentClientProvider.future))!;
    _expect((await first.fetchVersion()).isOk, isTrue);
    _expect(a.count('/auth/login'), 1);
    _expect(
      a.seen.last.headers['cookie'],
      contains(sessionA),
      reason: 'the session was in use on A',
    );

    await c.read(profileSwitcherProvider).switchTo(profileTwo);
    final second = (await c.read(torrentClientProvider.future))!;
    _expect(second, isNot(same(first)));
    _expect((await second.fetchVersion()).isOk, isTrue);

    _expect(b.count('/auth/login'), 1, reason: 'B logs in for itself');
    _expect(b.seen.first.path, endsWith('/auth/login'));
    for (final s in b.seen) {
      _expect(s.headers.values.join(' '), isNot(contains(sessionA)));
    }
    _expect(b.seen.last.headers['cookie'], contains(sessionB));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    _expect(a.seen, hasLength(2), reason: 'login and version only');
  });

  test('a Transmission session id of the first profile is never sent to the '
      'second', () async {
    Future<void> transmission(HttpRequest r, _Origin o, String id) async {
      if (r.headers.value('x-transmission-session-id') != id) {
        r.response
          ..statusCode = 409
          ..headers.set('x-transmission-session-id', id);
        return;
      }
      _json(r, {
        'result': 'success',
        'arguments': {'version': '4.0.5 (abc)', 'rpc-version': 17},
      });
    }

    await start(
      (r, o) => transmission(r, o, sessionA),
      (r, o) => transmission(r, o, sessionB),
    );
    await servers(ServiceKind.transmission);
    final keep = c.listen(torrentClientProvider, (_, _) {});
    addTearDown(keep.close);

    final first = (await c.read(torrentClientProvider.future))!;
    _expect((await first.fetchVersion()).isOk, isTrue);
    _expect(a.seen.map((s) => s.headers['x-transmission-session-id']), [
      null,
      sessionA,
    ]);

    await c.read(profileSwitcherProvider).switchTo(profileTwo);
    final second = (await c.read(torrentClientProvider.future))!;
    _expect((await second.fetchVersion()).isOk, isTrue);

    _expect(b.seen.map((s) => s.headers['x-transmission-session-id']), [
      null,
      sessionB,
    ], reason: 'the first request of B carries no session id');
    for (final s in b.seen) {
      _expect(s.headers.values.join(' '), isNot(contains(sessionA)));
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    _expect(a.seen, hasLength(2));
  });

  group('dashboard', () {
    Future<void> sonarr(HttpRequest r, _Origin o, String title) async {
      final path = r.uri.path;
      if (path.endsWith('queue')) {
        _json(r, dash.page([dash.queueJson(id: 1, title: title)]));
      } else if (path.endsWith('calendar')) {
        _json(r, [
          dash.episodeJson(
            id: 1,
            seriesId: 1,
            series: title,
            airDateUtc: '2026-03-11T12:00:00Z',
          ),
        ]);
      } else if (path.endsWith('history')) {
        _json(r, dash.page(const []));
      } else {
        r.response.statusCode = 404;
      }
    }

    List<Override> dashboardOverrides() => [
      firstFrameDoneProvider.overrideWith(_Done.new),
      dashboardSourcesProvider.overrideWithValue({
        ServiceKind.sonarr: sonarrDashboardSource,
      }),
      clockProvider.overrideWithValue(() => dash.fixedNow),
    ];

    /// The titles and the server ids the dashboard shows.
    String shown(DashboardSnapshot s) {
      final out = <String>[];
      void slices<T>(CardState<T> state, void Function(T) onValue) {
        if (state is! CardData<T>) return;
        for (final slice in state.slices) {
          out.add('server=${slice.serverId}');
          if (slice is SliceData<T>) onValue(slice.value);
        }
      }

      void items(List<MediaItem> v) => out.addAll(v.map((i) => i.title));
      slices<List<MediaItem>>(s.upcoming, items);
      slices<List<MediaItem>>(s.recent, items);
      slices<ActivitySummary>(s.activity, (_) {});
      return out.join(' ');
    }

    test('shows only the new profile\'s data, and the old profile\'s cache '
        'rows survive', () async {
      final titleA = ['Only', 'On', 'A'].join('');
      final titleB = ['Only', 'On', 'B'].join('');
      await start(
        (r, o) => sonarr(r, o, titleA),
        (r, o) => sonarr(r, o, titleB),
        extra: dashboardOverrides(),
      );
      final ids = await servers(ServiceKind.sonarr);
      final sub = c.listen(dashboardProvider, (_, _) {});
      addTearDown(sub.close);
      await until(() => a.count('calendar') > 0, why: 'A is loaded');
      await until(
        () => shown(c.read(dashboardProvider)).contains(titleA),
        why: 'A is shown',
      );
      // A's cache row is written by the load.
      await until(
        () => _cacheKeysOf(db, ids.a).then((k) => k.isNotEmpty),
        why: 'A cached',
      );
      final cachedBefore = await _cacheKeysOf(db, ids.a);

      await c.read(profileSwitcherProvider).switchTo(profileTwo);
      await until(
        () => shown(c.read(dashboardProvider)).contains(titleB),
        why: 'B is shown',
      );
      await pumpEventQueue();

      final snapshot = shown(c.read(dashboardProvider));
      _expect(snapshot, isNot(contains(titleA)));
      _expect(snapshot, contains(titleB));
      _expect(snapshot, isNot(contains(ids.a)));
      _expect(
        await _cacheKeysOf(db, ids.a),
        cachedBefore,
        reason: 'the inactive profile\'s rows are not pruned',
      );
      _expect(await _cacheKeysOf(db, ids.b), isNotEmpty);
    });

    test('a load of A still in flight at the switch shows nothing of A and '
        'caches nothing for A', () async {
      final titleA = ['Only', 'On', 'A'].join('');
      final titleB = ['Only', 'On', 'B'].join('');
      await start(
        (r, o) => sonarr(r, o, titleA),
        (r, o) => sonarr(r, o, titleB),
        extra: dashboardOverrides(),
      );
      final ids = await servers(ServiceKind.sonarr);
      final hold = Completer<void>();
      a.gate = hold;
      final sub = c.listen(dashboardProvider, (_, _) {});
      addTearDown(sub.close);
      await until(() => a.seen.isNotEmpty, why: 'A is being asked');

      await c.read(profileSwitcherProvider).switchTo(profileTwo);
      hold.complete();
      await until(
        () => shown(c.read(dashboardProvider)).contains(titleB),
        why: 'B is shown',
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));

      _expect(shown(c.read(dashboardProvider)), isNot(contains(titleA)));
      _expect(await _cacheKeysOf(db, ids.a), isEmpty);
    });

    test(
      'the stored server ids used by the prune span every profile',
      () async {
        await start(ok, ok);
        final ids = await servers(ServiceKind.sonarr);
        _expect(await c.read(dashboardServerIdsProvider)(), {ids.a, ids.b});
      },
    );
  });
}

class _NoNavigator implements ProfileNavigator {
  @override
  void goToRoot() {}
}

/// The cache keys stored for [serverId].
Future<List<String>> _cacheKeysOf(AppDatabase db, String serverId) async {
  final rows = await db.select(db.cachedPayloadRows).get();
  return [
    for (final r in rows)
      if (r.serverId == serverId) r.key,
  ];
}

void main() {
  _scenarios(
    (name, _) => test(name, () => _inIsolate(name)),
    group,
    (_) {},
    (_) {},
    (_) {},
  );
}

/// Top-level: the closure sent to the isolate captures only the name.
Future<void> _inIsolate(String name) => Isolate.run(() => _runScenario(name));

Future<void> _runScenario(String name) async {
  final bodies = <String, Future<void> Function()>{};
  final downs = <FutureOr<void> Function()>[];
  _scenarios(
    (n, body) => bodies[n] = body,
    (_, body) => body(),
    (_) {},
    downs.add,
    downs.add,
  );
  try {
    await bodies[name]!();
  } finally {
    for (final down in downs.reversed) {
      await down();
    }
  }
}
