// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:consolarr/consolarr.dart';
import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/data/profile_state_keys.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/src/database/app_database.dart';
import 'package:consolarr/src/startup.dart';
import 'package:core/core.dart' show ServiceKind;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'settings/profiles_support.dart';
import 'shell/shell_support.dart' show stubDestinations;

/// Records every provider created before the first frame is done.
base class _EarlyReads extends ProviderObserver {
  bool firstFrameDone = false;
  final List<Object> early = [];

  @override
  void didAddProvider(ProviderObserverContext context, Object? value) {
    if (!firstFrameDone) early.add(context.provider);
  }

  @override
  void didUpdateProvider(
    ProviderObserverContext context,
    Object? previousValue,
    Object? newValue,
  ) {
    if (context.provider == firstFrameDoneProvider && newValue == true) {
      firstFrameDone = true;
    }
  }
}

class _SpyFirstFrame extends FirstFrameDone {
  _SpyFirstFrame(this.reads);

  final _EarlyReads reads;

  @override
  void markDone() {
    reads.firstFrameDone = true;
    super.markDone();
  }
}

/// Lets the launch work finish: storage and isolate work needs real time,
/// the streams need the test clock.
Future<void> _pumpAll(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
}

void main() {
  late ProfilesEnv env;
  late GoRouter router;
  late ProviderContainer seed;
  _EarlyReads? reads;

  /// Seeds storage with [prepare] (a container over the same database), then
  /// starts the real app on it.
  Future<void> launch(
    WidgetTester tester,
    Future<void> Function(ProviderContainer c) prepare, {
    bool locked = false,
  }) async {
    env = ProfilesEnv()..locked = locked;
    env.disposeAfter(tester);
    router = buildRouter(destinations: stubDestinations());
    addTearDown(router.dispose);
    seed = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(env.db),
        secretStoreProvider.overrideWithValue(env.secrets),
      ],
    );
    await prepare(seed);
    seed.dispose();
    reads = _EarlyReads();
    await tester.pumpWidget(
      ProviderScope(
        observers: [reads!],
        overrides: [
          ...env.overrides,
          firstFrameDoneProvider.overrideWith(() => _SpyFirstFrame(reads!)),
          routerProvider.overrideWith((ref) => router),
        ],
        child: const ConsolarrApp(),
      ),
    );
  }

  String where() => router.routerDelegate.currentConfiguration.uri.path;

  test('startupProfileToSwitchTo picks only an existing, other, fixed '
      'profile', () {
    const a = ConnectionProfile(id: 'a', name: '', sortOrder: 0);
    const b = ConnectionProfile(id: 'b', name: 'B', sortOrder: 1);
    String? pick(ProfileStartupMode m, {String active = 'a'}) =>
        startupProfileToSwitchTo(
          mode: m,
          profiles: const [a, b],
          activeId: active,
        );
    expect(pick(const LastUsedProfile()), isNull);
    expect(pick(const FixedProfile('b')), 'b');
    expect(pick(const FixedProfile('b'), active: 'b'), isNull);
    expect(pick(const FixedProfile('gone')), isNull);
  });

  group('the startup profile', () {
    testWidgets('last (the default) keeps the profile used last', (
      tester,
    ) async {
      late String workId;
      await launch(tester, (c) async {
        workId = await addProfileTo(c, 'Work');
        await c.read(connectionProfileRepositoryProvider).setActive(workId);
      });
      await _pumpAll(tester);
      expect(await env.activeId(), workId);
      expect(env.navigator.roots, 0, reason: 'nothing was switched');
    });

    testWidgets('a fixed profile is made active at launch', (tester) async {
      late String workId;
      await launch(tester, (c) async {
        workId = await addProfileTo(c, 'Work');
        await c
            .read(connectionProfileRepositoryProvider)
            .setStartupMode(FixedProfile(workId));
      });
      expect(await env.activeId(), defaultProfileId, reason: 'not yet');
      await _pumpAll(tester);
      expect(await env.activeId(), workId);
      expect(env.navigator.roots, 1);
      expect(
        [
          for (var i = 0; i < env.analytics.events.length; i++)
            if (env.analytics.events[i] != 'servers_screen_viewed')
              '${env.analytics.events[i]} ${env.analytics.parameters[i]}',
        ],
        ['servers_profile_switched {source: startup}'],
      );
    });

    testWidgets('a fixed profile that no longer exists falls back to last', (
      tester,
    ) async {
      await launch(tester, (c) async {
        await addProfileTo(c, 'Work');
        // Written straight to storage: a dangling id left by an older build.
        await env.db
            .into(env.db.appStateRows)
            .insertOnConflictUpdate(
              AppStateRowsCompanion.insert(
                key: ProfileStateKeys.startup,
                value: 'gone',
              ),
            );
      });
      await _pumpAll(tester);
      expect(await env.activeId(), defaultProfileId);
      expect(env.navigator.roots, 0);
    });
  });

  group('the startup server', () {
    testWidgets('opens its service only after the first frame', (tester) async {
      late String id;
      await launch(tester, (c) async {
        id = (await addServerTo(c, 'sonarr')).profile.id;
        await c.read(serverRepositoryProvider).setStartup(id);
      });
      expect(reads!.firstFrameDone, isTrue);
      expect(where(), '/', reason: 'the first frame is the dashboard');
      await _pumpAll(tester);
      expect(where(), '/sonarr');
      expect(
        await env.servers!.activeId(ServiceKind.sonarr),
        id,
        reason: 'it is also the active server of its kind',
      );
    });

    testWidgets('a startup server of another profile is ignored', (
      tester,
    ) async {
      await launch(tester, (c) async {
        final work = await addProfileTo(c, 'Work');
        final repo = c.read(connectionProfileRepositoryProvider);
        await repo.setActive(work);
        final id = (await addServerTo(c, 'sonarr')).profile.id;
        await c.read(serverRepositoryProvider).setStartup(id);
        await repo.setActive(defaultProfileId);
      });
      await _pumpAll(tester);
      expect(where(), '/');
    });

    testWidgets('with the app lock on, nothing happens until unlock', (
      tester,
    ) async {
      await launch(tester, (c) async {
        final id = (await addServerTo(c, 'sonarr')).profile.id;
        await c.read(serverRepositoryProvider).setStartup(id);
      }, locked: true);
      await _pumpAll(tester);
      expect(where(), '/', reason: 'locked: no navigation');
      expect(env.navigator.roots, 0);

      // Unlock: the lock flag changes, and the provider re-reads without the
      // initial lock.
      final flag = env.containerOf(tester).read(lockFlagProvider.notifier)
        ..lock(on: true);
      await tester.pump();
      env.locked = false;
      flag.lock(on: false);
      await _pumpAll(tester);
      expect(where(), '/sonarr');
    });
  });

  group('the lock comes back on during startup', () {
    testWidgets('startup runs again at the next unlock, applied once', (
      tester,
    ) async {
      late String workId;
      await launch(tester, (c) async {
        workId = await addProfileTo(c, 'Work');
        await c
            .read(connectionProfileRepositoryProvider)
            .setStartupMode(FixedProfile(workId));
        // The startup server belongs to the profile that startup switches to.
        await c.read(connectionProfileRepositoryProvider).setActive(workId);
        final id = (await addServerTo(c, 'sonarr')).profile.id;
        await c.read(serverRepositoryProvider).setStartup(id);
        await c
            .read(connectionProfileRepositoryProvider)
            .setActive(defaultProfileId);
      });
      final flag = env.containerOf(tester).read(lockFlagProvider.notifier);
      // The app is backgrounded right after the profile switch completed.
      env.navigator.onRoot = () => flag.lock(on: true);
      await _pumpAll(tester);
      expect(await env.activeId(), workId, reason: 'the switch was applied');
      expect(where(), '/', reason: 'locked before the server was opened');

      env.navigator.onRoot = null;
      flag.lock(on: false);
      await _pumpAll(tester);
      expect(where(), '/sonarr', reason: 'the next unlock finished startup');
      expect(env.navigator.roots, 1, reason: 'the switch ran exactly once');

      // Later lock cycles do not run startup a third time.
      flag.lock(on: true);
      await tester.pump();
      flag.lock(on: false);
      await _pumpAll(tester);
      expect(env.navigator.roots, 1);
    });
  });

  group('no read before the first frame', () {
    testWidgets('the startup work creates its providers only afterwards', (
      tester,
    ) async {
      await launch(tester, (c) async {
        final id = (await addServerTo(c, 'sonarr')).profile.id;
        await c.read(serverRepositoryProvider).setStartup(id);
        await c
            .read(connectionProfileRepositoryProvider)
            .setStartupMode(const LastUsedProfile());
      });
      await _pumpAll(tester);
      final forbidden = <Object>{
        connectionProfileRepositoryProvider,
        profileSwitcherProvider,
        profilesProvider,
        activeProfileProvider,
        profileStartupModeProvider,
      };
      expect(
        reads!.early.where(forbidden.contains),
        isEmpty,
        reason: 'startup reads storage only after the first frame',
      );
      expect(where(), '/sonarr', reason: 'and it did run afterwards');
    });
  });

  group('names never leave the screen', () {
    testWidgets('a canary profile name is in no log line, breadcrumb or '
        'event', (tester) async {
      final canary = ['Canary', 'Startup', 'Profile'].join('-');
      await launch(tester, (c) async {
        final id = await addProfileTo(c, canary);
        await c
            .read(connectionProfileRepositoryProvider)
            .setStartupMode(FixedProfile(id));
      });
      await _pumpAll(tester);
      expect(await env.activeId(), isNot(defaultProfileId));

      final lines = [
        for (var i = 0; i < env.log.length; i++) env.log.entryAt(i).message,
      ];
      expect(lines, isNotEmpty);
      for (final line in lines) {
        expect(line, isNot(contains(canary)));
      }
      final crumbs = env.containerOf(tester).read(breadcrumbsProvider).entries;
      expect(
        crumbs.map((b) => b.toString()).join(' '),
        isNot(contains(canary)),
      );
      expect(env.analytics.events.join(' '), isNot(contains(canary)));
      expect(
        env.analytics.parameters.map((p) => p.toString()).join(' '),
        isNot(contains(canary)),
      );
    });
  });
}
