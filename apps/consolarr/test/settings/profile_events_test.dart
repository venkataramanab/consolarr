// SPDX-License-Identifier: GPL-3.0-or-later

// SRV-16 analytics: each profile action sends exactly one closed-enum event
// from its existing call site, a refused or failed action sends none, and no
// name, id, host or exact count travels with any of them.

import 'package:consolarr/features/servers/application/profile_switcher.dart';
import 'package:consolarr/features/servers/application/profiles_providers.dart';
import 'package:consolarr/features/servers/domain/connection_profile.dart';
import 'package:consolarr/features/servers/presentation/servers_list_screen.dart';
import 'package:consolarr/features/settings/presentation/profiles_screen.dart';
import 'package:consolarr/src/first_frame.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:observability/observability.dart';
import 'package:test_harness/test_harness.dart';

import 'profiles_support.dart';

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

/// `name {parameters}` for every event sent so far (screen views aside).
List<String> _sent(ProfilesEnv env) => [
  for (var i = 0; i < env.analytics.events.length; i++)
    if (env.analytics.events[i] != 'servers_screen_viewed')
      '${env.analytics.events[i]} ${env.analytics.parameters[i]}',
];

Future<ProviderContainer> _pumpScreen(
  WidgetTester tester,
  ProfilesEnv env,
  Widget screen,
) async {
  applyVariantView(tester, _v);
  env.disposeAfter(tester);
  await tester.pumpWidget(env.app(_v, Scaffold(body: screen)));
  final c = env.containerOf(tester);
  c.read(firstFrameDoneProvider.notifier).markDone();
  await _pumpAll(tester);
  return c;
}

void main() {
  group('profile manager call sites', () {
    testWidgets('create, rename, startup and switch each send one event', (
      tester,
    ) async {
      final env = ProfilesEnv();
      await _pumpScreen(tester, env, const ProfilesScreen());
      final l10n = AppLocalizations.of(
        tester.element(find.byType(ProfilesScreen)),
      );
      Future<void> enter(String text) async {
        await tester.enterText(find.byType(TextField), text);
        await tester.pumpAndSettle();
      }

      // A refused name sends nothing.
      await tester.tap(find.text(l10n.profilesAdd));
      await _pumpAll(tester);
      await enter('   ');
      await tester.tap(find.text(l10n.profilesNameCreate));
      await _pumpAll(tester);
      await tester.tap(find.text(l10n.settingsCancel));
      await _pumpAll(tester);
      expect(_sent(env), isEmpty);

      await tester.tap(find.text(l10n.profilesAdd));
      await _pumpAll(tester);
      await enter('Work');
      await tester.tap(find.text(l10n.profilesNameCreate));
      await _pumpAll(tester);
      expect(_sent(env), ['servers_profile_created {}']);

      await tester.tap(find.byTooltip(l10n.profilesRename('Work')));
      await _pumpAll(tester);
      await enter('Travel');
      await tester.tap(find.text(l10n.profilesNameSave));
      await _pumpAll(tester);
      expect(_sent(env).last, 'servers_profile_renamed {}');

      // Startup: a fixed profile, then back to the last used one.
      await tester.tap(find.text(l10n.profilesStartupTitle));
      await _pumpAll(tester);
      await tester.tap(find.text(shown('Travel')).last);
      await _pumpAll(tester);
      expect(_sent(env).last, 'settings_startup_profile_changed {mode: fixed}');
      await tester.tap(find.text(l10n.profilesStartupTitle));
      await _pumpAll(tester);
      await tester.tap(find.text(l10n.profilesStartupLast).last);
      await _pumpAll(tester);
      expect(_sent(env).last, 'settings_startup_profile_changed {mode: last}');

      // A switch from the manager says "settings".
      final id = (await env.storedProfiles()).last.id;
      await tester.tap(find.byKey(ValueKey('profile-switch-$id')));
      await _pumpAll(tester);
      expect(_sent(env).last, 'servers_profile_switched {source: settings}');

      // Deleting the active profile (it has no servers, and the dialog then
      // moves nothing to the first other profile): the fallback switch
      // comes from the delete, then one delete event.
      await tester.tap(find.byTooltip(l10n.profilesDelete('Travel')));
      await _pumpAll(tester);
      await tester.tap(find.text(l10n.profilesDeleteConfirm));
      await _pumpAll(tester);
      expect(_sent(env).sublist(_sent(env).length - 2), [
        'servers_profile_switched {source: delete}',
        'servers_profile_deleted {servers: moved}',
      ]);
    });
  });

  group('switcher', () {
    Future<ProviderContainer> container(WidgetTester tester, ProfilesEnv env) =>
        _pumpScreen(tester, env, const SizedBox());

    testWidgets('names its source; a refused or repeated switch sends '
        'nothing', (tester) async {
      final env = ProfilesEnv();
      final c = await container(tester, env);
      final work = await addProfileTo(c, 'Work');
      final switcher = c.read(profileSwitcherProvider);

      expect(
        await switcher.switchTo(
          defaultProfileId,
          source: ProfileSwitchSourceParam.drawer,
        ),
        ProfileSwitchResult.alreadyActive,
      );
      expect(
        await switcher.switchTo(
          'nope',
          source: ProfileSwitchSourceParam.drawer,
        ),
        ProfileSwitchResult.unknownProfile,
      );
      c.read(lockFlagProvider.notifier).lock(on: true);
      expect(
        await switcher.switchTo(work, source: ProfileSwitchSourceParam.drawer),
        ProfileSwitchResult.locked,
      );
      expect(_sent(env), isEmpty);
      c.read(lockFlagProvider.notifier).lock(on: false);

      expect(
        await switcher.switchTo(work, source: ProfileSwitchSourceParam.drawer),
        ProfileSwitchResult.switched,
      );
      expect(
        await switcher.switchTo(
          defaultProfileId,
          source: ProfileSwitchSourceParam.startup,
        ),
        ProfileSwitchResult.switched,
      );
      expect(_sent(env), [
        'servers_profile_switched {source: drawer}',
        'servers_profile_switched {source: startup}',
      ]);
    });

    testWidgets('delete: moved or deleted, and nothing for a refused one', (
      tester,
    ) async {
      final env = ProfilesEnv();
      final c = await container(tester, env);
      final a = await addProfileTo(c, 'A');
      final b = await addProfileTo(c, 'B');
      final switcher = c.read(profileSwitcherProvider);

      expect(
        await switcher.deleteProfile('nope', const DeleteServers()),
        ProfileDeleteOutcome.unknownProfile,
      );
      expect(_sent(env), isEmpty);

      expect(
        await switcher.deleteProfile(a, MoveServersTo(b)),
        ProfileDeleteOutcome.deleted,
      );
      expect(
        await switcher.deleteProfile(b, const DeleteServers()),
        ProfileDeleteOutcome.deleted,
      );
      expect(_sent(env), [
        'servers_profile_deleted {servers: moved}',
        'servers_profile_deleted {servers: deleted}',
      ]);

      // The last profile cannot go: no event.
      expect(
        await switcher.deleteProfile(defaultProfileId, const DeleteServers()),
        ProfileDeleteOutcome.lastProfile,
      );
      expect(_sent(env), hasLength(2));
    });
  });

  group('servers list', () {
    testWidgets('moving a server sends its kind only', (tester) async {
      final env = ProfilesEnv();
      final c = await _pumpScreen(tester, env, const ServersListScreen());
      final l10n = AppLocalizations.of(
        tester.element(find.byType(ServersListScreen)),
      );
      await addServerTo(c, 'one', name: 'One');
      await addProfileTo(c, 'Work');
      await _pumpAll(tester);

      await tester.tap(find.byTooltip(l10n.serverMenuTooltip('One')));
      await _pumpAll(tester);
      await tester.tap(find.text(l10n.serverActionMoveToProfile));
      await _pumpAll(tester);
      await tester.tap(find.text(l10n.serversCancel));
      await _pumpAll(tester);
      expect(_sent(env), isEmpty, reason: 'cancel sends nothing');

      await tester.tap(find.byTooltip(l10n.serverMenuTooltip('One')));
      await _pumpAll(tester);
      await tester.tap(find.text(l10n.serverActionMoveToProfile));
      await _pumpAll(tester);
      await tester.tap(find.text(shown('Work')));
      await _pumpAll(tester);
      expect(_sent(env), ['servers_moved_to_profile {service_kind: sonarr}']);
    });
  });
}
