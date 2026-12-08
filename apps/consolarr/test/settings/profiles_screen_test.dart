// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/application/servers_providers.dart';
import 'package:consolarr/features/servers/data/drift_connection_profile_repository.dart';
import 'package:consolarr/features/servers/data/server_secret_keys.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/domain/server_models.dart';
import 'package:consolarr/features/settings/presentation/profiles_screen.dart';
import 'package:consolarr/src/providers.dart' show databaseProvider;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:security/security.dart';
import 'package:test_harness/test_harness.dart';

import 'profiles_support.dart';

const _v = HarnessVariant(
  size: Size(360, 800),
  textScale: 1,
  locale: Locale('en'),
  brightness: Brightness.dark,
);

AppLocalizations _l10n(WidgetTester tester) =>
    AppLocalizations.of(tester.element(find.byType(ProfilesScreen)));

Future<ProviderContainer> _pump(
  WidgetTester tester,
  ProfilesEnv env, {
  HarnessVariant variant = _v,
}) async {
  applyVariantView(tester, variant);
  env.disposeAfter(tester);
  await tester.pumpWidget(env.app(variant, const ProfilesScreen()));
  await _pumpAll(tester);
  return env.containerOf(tester);
}

Future<T> _real<T>(WidgetTester tester, Future<T> Function() body) async {
  final value = await ProfilesEnv.real(tester, body);
  await _pumpAll(tester);
  return value;
}

/// Lets storage work and stream deliveries (which need the test clock to
/// move) finish, then settles the frames.
Future<void> _pumpAll(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  await tester.pumpAndSettle();
}

Finder _button(String tooltip) => find.ancestor(
  of: find.byTooltip(tooltip),
  matching: find.byType(IconButton),
);

String? _focusedTooltip() => FocusManager.instance.primaryFocus?.context
    ?.findAncestorWidgetOfExactType<IconButton>()
    ?.tooltip;

Future<List<String>> _order(ProfilesEnv env) async => [
  for (final p in await env.storedProfiles()) p.id,
];

Future<void> _openDialogAndEnter(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await _pumpAll(tester);
}

/// A reorder that fails only once the test says so.
class _SlowFailingReorder extends DriftConnectionProfileRepository {
  _SlowFailingReorder({required super.db, required super.servers});

  final Completer<void> gate = Completer<void>();

  @override
  Future<void> reorder(List<String> idsInOrder) async {
    await gate.future;
    throw StateError('storage failed');
  }
}

void main() {
  group('states', () {
    testWidgets('one profile: the built-in one reads "Default", is active, '
        'has no delete or move buttons and says why', (tester) async {
      final env = ProfilesEnv();
      await _pump(tester, env);
      final l10n = _l10n(tester);
      expect(find.text(l10n.profileDefaultName), findsWidgets);
      expect(find.text(l10n.profilesActiveBadge), findsOneWidget);
      expect(find.text(l10n.profilesServerCount(0)), findsOneWidget);
      expect(
        find.byTooltip(l10n.profilesDelete(l10n.profileDefaultName)),
        findsNothing,
      );
      expect(
        find.byTooltip(l10n.profilesMoveUp(l10n.profileDefaultName)),
        findsNothing,
      );
      expect(
        find.byTooltip(l10n.profilesMoveDown(l10n.profileDefaultName)),
        findsNothing,
      );
      expect(find.text(l10n.profilesLastNote), findsOneWidget);
      expect(
        find.byTooltip(l10n.profilesRename(l10n.profileDefaultName)),
        findsOneWidget,
      );
      // Stored empty, shown localized.
      expect(await _order(env), [defaultProfileId]);
      expect((await env.storedProfiles()).single.name, isEmpty);
    });

    testWidgets('several profiles: in order, one active, the others can be '
        'switched to, every one can be deleted', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final work = await _real(tester, () => addProfileTo(c, 'Work'));
      await _real(tester, () => addProfileTo(c, 'Travel'));
      final l10n = _l10n(tester);

      final titles = tester
          .widgetList<Text>(find.byKey(const ValueKey('profile-title')))
          .map((t) => t.data)
          .toList();
      expect(titles, [l10n.profileDefaultName, shown('Work'), shown('Travel')]);
      expect(find.text(l10n.profilesActiveBadge), findsOneWidget);
      expect(find.byKey(ValueKey('profile-switch-$work')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('profile-switch-default')),
        findsNothing,
      );
      for (final name in ['Work', 'Travel', l10n.profileDefaultName]) {
        expect(find.byTooltip(l10n.profilesDelete(name)), findsOneWidget);
      }
      expect(find.text(l10n.profilesLastNote), findsNothing);
    });

    testWidgets('each row says how many servers it holds', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final repo = c.read(connectionProfileRepositoryProvider);
      final work = await _real(tester, () => addProfileTo(c, 'Work'));
      await _real(tester, () async {
        await addServerTo(c, 'one');
        await addServerTo(c, 'two');
        await repo.setActive(work);
        await addServerTo(c, 'three');
      });
      final l10n = _l10n(tester);
      expect(find.text(l10n.profilesServerCount(2)), findsOneWidget);
      expect(find.text(l10n.profilesServerCount(1)), findsOneWidget);
    });

    testWidgets('loading shows skeletons and neither the add row nor a '
        'spinner', (tester) async {
      applyVariantView(tester, _v);
      await tester.pumpWidget(
        ProfilesEnv.withScope(
          _v,
          const ProfilesScreen(),
          fakeProfileState(profiles: const [], loading: true),
        ),
      );
      await tester.pump();
      await tester.pump();
      final l10n = _l10n(tester);
      expect(find.text(l10n.profilesTitle), findsOneWidget);
      expect(find.text(l10n.profilesAdd), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expectNoFrameworkExceptions(tester);
    });

    testWidgets('a load error offers a retry that recovers', (tester) async {
      applyVariantView(tester, _v);
      var fail = true;
      final profiles = [profileOf(defaultProfileId, '', 0)];
      await tester.pumpWidget(
        ProfilesEnv.withScope(
          _v,
          const ProfilesScreen(),
          fakeProfileState(
            profiles: profiles,
            source: () => fail
                ? Stream<List<ConnectionProfile>>.error(StateError('x'))
                : Stream.value(profiles),
          ),
        ),
      );
      await _pumpAll(tester);
      final l10n = _l10n(tester);
      expect(find.text(l10n.profilesLoadErrorHeadline), findsOneWidget);
      expect(find.text(l10n.profilesAdd), findsNothing);
      fail = false;
      await tester.tap(find.text(l10n.serversRetry));
      await _pumpAll(tester);
      expect(find.text(l10n.profilesLoadErrorHeadline), findsNothing);
      expect(find.text(l10n.profilesAdd), findsOneWidget);
    });
  });

  group('names are user text: isolated and ellipsized', () {
    testWidgets('an Arabic name in the English UI and an English name in '
        'the Arabic UI are isolated', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      await _real(tester, () => addProfileTo(c, arabicName));
      expect(find.text(shown(arabicName)), findsOneWidget);
      expect(find.text(arabicName), findsNothing, reason: 'never raw');
      // Names inside messages are isolated by the message itself.
      final l10n = _l10n(tester);
      expect(find.byTooltip(l10n.profilesDelete(arabicName)), findsOneWidget);
      expect(l10n.profilesDelete(arabicName), contains(shown(arabicName)));
    });

    testWidgets('an English name in the Arabic UI is isolated', (tester) async {
      const ar = HarnessVariant(
        size: Size(360, 800),
        textScale: 1,
        locale: Locale('ar'),
        brightness: Brightness.dark,
      );
      final env = ProfilesEnv();
      final c = await _pump(tester, env, variant: ar);
      await _real(tester, () => addProfileTo(c, englishName));
      expect(find.text(shown(englishName)), findsOneWidget);
      expect(find.text(englishName), findsNothing);
    });

    testWidgets('a long name is ellipsized, never overflows', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final name = List.filled(maxProfileNameLength, 'W').join();
      await _real(tester, () => addProfileTo(c, name));
      final title = tester.widget<Text>(find.text(shown(name)));
      expect(title.overflow, TextOverflow.ellipsis);
      expect(title.maxLines, isNotNull);
      expectNoFrameworkExceptions(tester);
    });
  });

  group('add and rename', () {
    testWidgets('a name is trimmed, 1 to 40 characters, free of control '
        'characters; refused names keep the dialog open', (tester) async {
      final env = ProfilesEnv();
      await _pump(tester, env);
      final l10n = _l10n(tester);
      await tester.tap(find.text(l10n.profilesAdd));
      await _pumpAll(tester);
      expect(find.text(l10n.profilesNewTitle), findsOneWidget);

      Future<void> expectRefused(String input, String message) async {
        await _openDialogAndEnter(tester, input);
        await tester.tap(find.text(l10n.profilesNameCreate));
        await _pumpAll(tester);
        expect(find.text(message), findsOneWidget, reason: 'for "$input"');
        expect(find.text(l10n.profilesNewTitle), findsOneWidget);
      }

      await expectRefused('', l10n.profilesNameEmpty);
      await expectRefused('   ', l10n.profilesNameEmpty);
      await expectRefused(
        List.filled(maxProfileNameLength + 1, 'a').join(),
        l10n.profilesNameTooLong(maxProfileNameLength),
      );
      await expectRefused(
        'a${String.fromCharCode(7)}b',
        l10n.profilesNameInvalid,
      );
      await expectRefused(
        '${String.fromCharCode(0x202e)}abc',
        l10n.profilesNameInvalid,
      );
      expect(await _order(env), [defaultProfileId], reason: 'none made');

      await _openDialogAndEnter(tester, '  Work  ');
      await tester.tap(find.text(l10n.profilesNameCreate));
      await _pumpAll(tester);
      expect(find.text(l10n.profilesNewTitle), findsNothing);
      expect(find.text(shown('Work')), findsOneWidget, reason: 'trimmed');

      // Exactly 40 characters and a duplicate are fine.
      await tester.tap(find.text(l10n.profilesAdd));
      await _pumpAll(tester);
      await _openDialogAndEnter(tester, 'Work');
      await tester.tap(find.text(l10n.profilesNameCreate));
      await _pumpAll(tester);
      expect(find.text(shown('Work')), findsNWidgets(2));
      await tester.tap(find.text(l10n.profilesAdd));
      await _pumpAll(tester);
      await _openDialogAndEnter(
        tester,
        List.filled(maxProfileNameLength, 'b').join(),
      );
      await tester.tap(find.text(l10n.profilesNameCreate));
      await _pumpAll(tester);
      expect((await _order(env)), hasLength(4));
    });

    testWidgets('cancel creates nothing', (tester) async {
      final env = ProfilesEnv();
      await _pump(tester, env);
      final l10n = _l10n(tester);
      await tester.tap(find.text(l10n.profilesAdd));
      await _pumpAll(tester);
      await _openDialogAndEnter(tester, 'Nope');
      await tester.tap(find.text(l10n.settingsCancel));
      await _pumpAll(tester);
      expect(await _order(env), [defaultProfileId]);
    });

    testWidgets('renaming the built-in profile stores the name; an invalid '
        'name changes nothing', (tester) async {
      final env = ProfilesEnv();
      await _pump(tester, env);
      final l10n = _l10n(tester);
      await tester.tap(
        find.byTooltip(l10n.profilesRename(l10n.profileDefaultName)),
      );
      await _pumpAll(tester);
      expect(find.text(l10n.profilesRenameTitle), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );

      await _openDialogAndEnter(tester, '   ');
      await tester.tap(find.text(l10n.profilesNameSave));
      await _pumpAll(tester);
      expect(find.text(l10n.profilesNameEmpty), findsOneWidget);

      await _openDialogAndEnter(tester, englishName);
      await tester.tap(find.text(l10n.profilesNameSave));
      await _pumpAll(tester);
      expect(find.text(l10n.profilesRenameTitle), findsNothing);
      expect(find.text(shown(englishName)), findsWidgets);
      final stored = await env.storedProfiles();
      expect(stored.single.name, englishName);
      expect(stored.single.id, defaultProfileId);
    });

    testWidgets('the rename field starts with the current name', (
      tester,
    ) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      await _real(tester, () => addProfileTo(c, 'Work'));
      final l10n = _l10n(tester);
      await tester.tap(find.byTooltip(l10n.profilesRename('Work')));
      await _pumpAll(tester);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Work',
      );
    });
  });

  group('reorder with buttons', () {
    testWidgets('a failing reorder that ends after the screen is gone '
        'throws nothing', (tester) async {
      final env = ProfilesEnv();
      env.disposeAfter(tester);
      applyVariantView(tester, _v);
      late _SlowFailingReorder repo;
      await tester.pumpWidget(
        ProfilesEnv.withScope(_v, const ProfilesScreen(), [
          ...env.overrides,
          connectionProfileRepositoryProvider.overrideWith(
            (ref) => repo = _SlowFailingReorder(
              db: ref.watch(databaseProvider),
              servers: ref.watch(serverRepositoryProvider),
            ),
          ),
        ]),
      );
      await _pumpAll(tester);
      final c = env.containerOf(tester);
      await _real(tester, () => addProfileTo(c, 'Work'));
      final l10n = _l10n(tester);

      await tester.tap(_button(l10n.profilesMoveDown(l10n.profileDefaultName)));
      await tester.pump();
      // The screen goes away while the reorder is still pending.
      await tester.pumpWidget(const SizedBox());
      repo.gate.complete();
      await _pumpAll(tester);
      expectNoFrameworkExceptions(tester);
    });

    testWidgets('moves a profile, keeps focus on the moved row\'s button and '
        'announces the new position', (tester) async {
      final handle = tester.ensureSemantics();
      final said = captureAnnouncements(tester);
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final work = await _real(tester, () => addProfileTo(c, 'Work'));
      final travel = await _real(tester, () => addProfileTo(c, 'Travel'));
      final l10n = _l10n(tester);
      final home = l10n.profileDefaultName;

      // The first row cannot go up; the last cannot go down.
      expect(
        tester.widget<IconButton>(_button(l10n.profilesMoveUp(home))).onPressed,
        isNull,
      );
      expect(
        tester
            .widget<IconButton>(_button(l10n.profilesMoveDown('Travel')))
            .onPressed,
        isNull,
      );

      await tester.tap(_button(l10n.profilesMoveDown(home)));
      await _pumpAll(tester);
      expect(await _order(env), [work, defaultProfileId, travel]);
      expect(_focusedTooltip(), l10n.profilesMoveDown(home));
      expect(said.last, l10n.profilesMovedAnnouncement(home, 2, 3));

      await tester.tap(_button(l10n.profilesMoveUp('Travel')));
      await _pumpAll(tester);
      expect(await _order(env), [work, travel, defaultProfileId]);
      expect(_focusedTooltip(), l10n.profilesMoveUp('Travel'));
      expect(said.last, l10n.profilesMovedAnnouncement('Travel', 2, 3));

      // It reaches the top: its "up" button is disabled now, so the focus
      // goes to the other button of the same row instead of getting lost.
      await tester.tap(_button(l10n.profilesMoveUp('Travel')));
      await _pumpAll(tester);
      expect(await _order(env), [travel, work, defaultProfileId]);
      expect(_focusedTooltip(), l10n.profilesMoveDown('Travel'));
      expect(said.last, l10n.profilesMovedAnnouncement('Travel', 1, 3));
      expectNoFrameworkExceptions(tester);
      handle.dispose();
    });
  });

  group('startup choice', () {
    testWidgets('defaults to last used and persists a fixed profile', (
      tester,
    ) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final work = await _real(tester, () => addProfileTo(c, 'Work'));
      final l10n = _l10n(tester);
      expect(find.text(l10n.profilesStartupLast), findsOneWidget);

      await tester.tap(find.text(l10n.profilesStartupTitle));
      await _pumpAll(tester);
      await tester.tap(find.text(shown('Work')).last);
      await _pumpAll(tester);
      expect(await env.startupMode(), FixedProfile(work));
      expect(find.text(shown('Work')), findsWidgets);

      await tester.tap(find.text(l10n.profilesStartupTitle));
      await _pumpAll(tester);
      await tester.tap(find.text(l10n.profilesStartupLast).last);
      await _pumpAll(tester);
      expect(await env.startupMode(), const LastUsedProfile());
    });

    testWidgets('the stored value is `last` or the profile id', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final work = await _real(tester, () => addProfileTo(c, 'Work'));
      final l10n = _l10n(tester);
      await tester.tap(find.text(l10n.profilesStartupTitle));
      await _pumpAll(tester);
      await tester.tap(find.text(shown('Work')).last);
      await _pumpAll(tester);
      final rows = await ProfilesEnv.real(
        tester,
        () => env.db.select(env.db.appStateRows).get(),
      );
      expect(rows.singleWhere((r) => r.key == 'profiles.startup').value, work);
    });
  });

  group('switching', () {
    testWidgets('goes through ProfileSwitcher: active, images cleared, epoch '
        'bumped, root shown', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final work = await _real(tester, () => addProfileTo(c, 'Work'));
      env.images.putIfAbsent(
        'old',
        () => OneFrameImageStreamCompleter(Completer<ImageInfo>().future),
      );
      expect(env.images.liveImageCount, 1);

      await tester.tap(find.byKey(ValueKey('profile-switch-$work')));
      await _pumpAll(tester);

      expect(await env.activeId(), work);
      expect(env.navigator.roots, 1);
      expect(c.read(profileEpochProvider), 1);
      expect(env.images.liveImageCount, 0);
      expect(
        find.byKey(const ValueKey('profile-switch-default')),
        findsOneWidget,
      );
    });

    testWidgets('while the app is locked nothing switches and the screen '
        'says so', (tester) async {
      final env = ProfilesEnv()..locked = true;
      final c = await _pump(tester, env);
      final work = await _real(tester, () => addProfileTo(c, 'Work'));
      await tester.tap(find.byKey(ValueKey('profile-switch-$work')));
      await _pumpAll(tester);
      expect(env.navigator.roots, 0);
      expect(c.read(profileEpochProvider), 0);
      expect(find.text(_l10n(tester).profilesActionFailed), findsOneWidget);
    });
  });

  group('delete', () {
    Future<({String work, List<String> ids, List<PinKeyed> pins})> seed(
      WidgetTester tester,
      ProfilesEnv env,
      ProviderContainer c, {
      bool activeWork = false,
    }) async {
      final repo = c.read(connectionProfileRepositoryProvider);
      final work = await _real(tester, () => addProfileTo(c, 'Work'));
      final ids = <String>[];
      final pins = <PinKeyed>[];
      await _real(tester, () async {
        await repo.setActive(work);
        for (final host in ['one', 'two']) {
          final server = await addServerTo(c, 'work-$host');
          ids.add(server.profile.id);
          pins.add(PinKeyed(server, await pinFor(env.pins, server)));
        }
        if (!activeWork) await repo.setActive(defaultProfileId);
      });
      return (work: work, ids: ids, pins: pins);
    }

    Future<void> openDelete(WidgetTester tester, String name) async {
      await tester.tap(find.byTooltip(_l10n(tester).profilesDelete(name)));
      await _pumpAll(tester);
    }

    testWidgets('"move": the servers keep their ids, keys and pins', (
      tester,
    ) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final s = await seed(tester, env, c);
      final l10n = _l10n(tester);
      await openDelete(tester, 'Work');
      expect(find.text(l10n.profilesDeleteTitle('Work')), findsOneWidget);
      expect(find.text(l10n.profilesDeleteBodyServers(2)), findsOneWidget);
      expect(find.text(l10n.profilesDeleteMoveTarget), findsOneWidget);

      await tester.tap(find.text(l10n.profilesDeleteConfirm));
      await _pumpAll(tester);

      expect(await _order(env), [defaultProfileId]);
      final repo = c.read(serverRepositoryProvider);
      for (final p in s.pins) {
        final entry = await ProfilesEnv.real(
          tester,
          () => repo.find(p.server.profile.id),
        );
        expect(entry, isNotNull, reason: 'same id');
        expect(entry!.needsCredentials, isFalse);
        expect(entry.connectionProfileId, defaultProfileId);
        final creds = await ProfilesEnv.real(
          tester,
          () => repo.loadCredentials(entry.profile),
        );
        expect(creds.apiKey, isNotEmpty, reason: 'the key followed');
        expect(
          await ProfilesEnv.real(tester, () => env.pins.read(p.key)),
          isNotNull,
        );
      }
      expect(env.servers!.deleted, isEmpty, reason: 'nothing was deleted');
      expect(env.navigator.roots, 0, reason: 'it was not the active profile');
    });

    testWidgets('"move" lets the user pick the target', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final s = await seed(tester, env, c);
      final travel = await _real(tester, () => addProfileTo(c, 'Travel'));
      final l10n = _l10n(tester);
      await openDelete(tester, 'Work');
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(shown('Travel')),
        ),
      );
      await _pumpAll(tester);
      await tester.tap(find.text(l10n.profilesDeleteConfirm));
      await _pumpAll(tester);
      final entry = await ProfilesEnv.real(
        tester,
        () => c.read(serverRepositoryProvider).find(s.ids.first),
      );
      expect(entry!.connectionProfileId, travel);
    });

    testWidgets('"delete servers too": each goes through ServerRepository.'
        'delete, so its pin and secrets are gone', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final s = await seed(tester, env, c);
      final l10n = _l10n(tester);
      await openDelete(tester, 'Work');
      await tester.tap(find.text(l10n.profilesDeleteDropOption));
      await _pumpAll(tester);
      expect(find.text(l10n.profilesDeleteDropWarning), findsOneWidget);
      await tester.tap(find.text(l10n.profilesDeleteConfirm));
      await _pumpAll(tester);

      expect(await _order(env), [defaultProfileId]);
      expect(env.servers!.deleted, unorderedEquals(s.ids));
      for (final p in s.pins) {
        expect(
          await ProfilesEnv.real(tester, () => env.pins.read(p.key)),
          isNull,
          reason: 'the pin cannot be found',
        );
        expect(
          await ProfilesEnv.real(
            tester,
            () => c.read(serverRepositoryProvider).find(p.server.profile.id),
          ),
          isNull,
        );
        expect(
          await ProfilesEnv.real(
            tester,
            () =>
                env.secrets.read(ServerSecretKeys.apiKey(p.server.profile.id)),
          ),
          isNull,
          reason: 'its API key is gone',
        );
      }
    });

    testWidgets('deleting the ACTIVE profile switches first (through the '
        'switcher) and lands on the root', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final s = await seed(tester, env, c, activeWork: true);
      final l10n = _l10n(tester);
      env.images.putIfAbsent(
        'old',
        () => OneFrameImageStreamCompleter(Completer<ImageInfo>().future),
      );
      await openDelete(tester, 'Work');
      expect(
        find.text(l10n.profilesDeleteActiveNote(l10n.profileDefaultName)),
        findsOneWidget,
      );
      await tester.tap(find.text(l10n.profilesDeleteDropOption));
      await _pumpAll(tester);
      await tester.tap(find.text(l10n.profilesDeleteConfirm));
      await _pumpAll(tester);

      expect(
        env.activeAtDelete,
        everyElement(defaultProfileId),
        reason:
            'the active profile had already been switched when the '
            'servers went',
      );
      expect(env.activeAtDelete, hasLength(s.ids.length));
      expect(env.navigator.roots, 1, reason: 'one switch, one return to root');
      expect(c.read(profileEpochProvider), 1);
      expect(env.images.liveImageCount, 0);
      expect(await env.activeId(), defaultProfileId);
      expect(await _order(env), [defaultProfileId]);
    });

    testWidgets('deleting the active profile with "move" lands in the '
        'profile the servers moved to', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      await seed(tester, env, c, activeWork: true);
      final travel = await _real(tester, () => addProfileTo(c, 'Travel'));
      final l10n = _l10n(tester);
      await openDelete(tester, 'Work');
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(shown('Travel')),
        ),
      );
      await _pumpAll(tester);
      await tester.tap(find.text(l10n.profilesDeleteConfirm));
      await _pumpAll(tester);
      expect(await env.activeId(), travel);
      expect(env.navigator.roots, 1);
    });

    testWidgets('a profile without servers offers a plain confirmation', (
      tester,
    ) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      await _real(tester, () => addProfileTo(c, 'Empty'));
      final l10n = _l10n(tester);
      await openDelete(tester, 'Empty');
      expect(find.text(l10n.profilesDeleteBodyEmpty), findsOneWidget);
      expect(find.text(l10n.profilesDeleteMoveOption), findsNothing);
      expect(find.text(l10n.profilesDeleteDropOption), findsNothing);
      await tester.tap(find.text(l10n.profilesDeleteConfirm));
      await _pumpAll(tester);
      expect(await _order(env), [defaultProfileId]);
    });

    testWidgets('cancel keeps the profile and its servers', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final s = await seed(tester, env, c);
      final l10n = _l10n(tester);
      await openDelete(tester, 'Work');
      await tester.tap(find.text(l10n.settingsCancel));
      await _pumpAll(tester);
      expect(await _order(env), hasLength(2));
      expect(env.servers!.deleted, isEmpty);
      expect(
        await ProfilesEnv.real(tester, () => env.pins.read(s.pins.first.key)),
        isNotNull,
      );
    });

    testWidgets('the last profile cannot be deleted: no button, and the '
        'switcher refuses too', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final l10n = _l10n(tester);
      expect(
        find.byTooltip(l10n.profilesDelete(l10n.profileDefaultName)),
        findsNothing,
      );
      final outcome = await settle(
        tester,
        c
            .read(profileSwitcherProvider)
            .deleteProfile(defaultProfileId, const DeleteServers()),
      );
      expect(outcome, ProfileDeleteOutcome.lastProfile);
      expect(await _order(env), [defaultProfileId]);
      expect(env.navigator.roots, 0);
    });

    testWidgets('deleting the profile chosen for startup falls back to '
        '"last used"', (tester) async {
      final env = ProfilesEnv();
      final c = await _pump(tester, env);
      final work = await _real(tester, () => addProfileTo(c, 'Work'));
      final repo = c.read(connectionProfileRepositoryProvider);
      await _real(tester, () => repo.setStartupMode(FixedProfile(work)));
      final l10n = _l10n(tester);
      await openDelete(tester, 'Work');
      await tester.tap(find.text(l10n.profilesDeleteConfirm));
      await _pumpAll(tester);
      expect(await env.startupMode(), const LastUsedProfile());
      expect(find.text(l10n.profilesStartupLast), findsOneWidget);
    });
  });

  testWidgets('the screen tells analytics a screen name and nothing else', (
    tester,
  ) async {
    final env = ProfilesEnv();
    final c = await _pump(tester, env);
    await _real(tester, () => addProfileTo(c, 'Work'));
    expect(env.analytics.events, isNotEmpty);
    for (final p in env.analytics.parameters) {
      for (final v in p.values) {
        expect(v, isNot(contains('Work')));
        expect(v, isNot(contains(defaultProfileId)));
      }
    }
  });
}

class PinKeyed {
  const PinKeyed(this.server, this.key);
  final ServerEntry server;
  final PinKey key;
}
